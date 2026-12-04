import 'package:flutter/material.dart';

import '../../app/day_ticker.dart';
import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/course_repository.dart';
import '../../data/schedule_settings.dart';
import '../../schools/ntu/ntu_api.dart';
import '../../schools/ntu/ntu_models.dart';
import '../auth/login_page.dart';

/// 查询页状态机：idle 未查询 / loading 查询中 / success 成功（空列表即空结果）/
/// error 失败 / needLogin 未绑定（只提示登录、不发请求）。
enum _QueryStatus { idle, loading, success, error, needLogin }

/// 一条空教室结果的「不可用」判定：有备注（如「已被后勤收走」）或接口标记不可借用。
///
/// 结果区的默认过滤和卡片右侧状态标签共用它，保证「被隐藏的」与「标灰的」是同一批。
bool _isUnavailableRoom(NtuEmptyRoomItem room) =>
    room.note.trim().isNotEmpty || !room.canBorrow;

/// 空教室查询页：自带 Scaffold + AppBar，直接 `Navigator.push` 打开即可。
/// 数据来自 [CourseRepository.emptyRooms]，本页不缓存、不持久化。
class EmptyRoomPage extends StatefulWidget {
  const EmptyRoomPage({super.key});

  @override
  State<EmptyRoomPage> createState() => _EmptyRoomPageState();
}

class _EmptyRoomPageState extends State<EmptyRoomPage> {
  /// 校区选项：启秀 / 钟秀的 ID 还没确认，能点但只弹提示、不可选中。
  static const List<({String label, String? id})> _campusOptions = [
    (label: '啬园', id: '1'),
    (label: '启东', id: '5'),
    (label: '启秀', id: null),
    (label: '钟秀', id: null),
  ];

  int _week = 1;
  int _weekday = 1;
  int _section = 1;
  String _campusId = '1';
  _QueryStatus _status = _QueryStatus.idle;

  /// 上一次查询返回的全部房间（未做前端过滤；success 且为空 = 空结果）
  List<NtuEmptyRoomItem> _rooms = const [];

  /// 结果区前端筛选：教学楼，null = 全部（纯前端过滤 [_rooms]，不重新请求）
  String? _buildingFilter;

  /// 结果区前端筛选：是否连不可用（备注非空 / 不可借用）的教室一起显示
  bool _includeUnavailable = false;

  /// 上一次查询的条件摘要（「啬园校区 · 第 13 周 周四 第 1 节」），
  /// 结果标题用它，请求返回前再改 chip 也不会串台。
  String _resultSummary = '';

  String _errorText = '';
  bool _retryable = false;

  /// 上一次失败是「登录态过期」，这时要引导重新登录而不是重试。
  bool _needsRelogin = false;

  /// 请求序号：只认最后一次请求，旧请求晚到不会覆盖新结果。
  int _requestSeq = 0;

  /// 用户是否手动改过查询条件。跨天回前台时，只有没动过才自动跟随今天。
  bool _filtersTouched = false;

  @override
  void initState() {
    super.initState();
    _resetToNow();
    // 没绑定教务系统：直接进登录提示态，不浪费一次请求。
    if (!CourseRepository.instance.isBound) _status = _QueryStatus.needLogin;
    DayTicker.instance.addListener(_onDayChanged);
  }

  @override
  void dispose() {
    DayTicker.instance.removeListener(_onDayChanged);
    super.dispose();
  }

  void _resetToNow() {
    final now = DateTime.now();
    // 用全局口径的当前周（含「学期设置」里的人工 weekOffset）
    _week = ScheduleSettings.instance.currentWeek(now);
    _weekday = now.weekday;
    // 默认节次按当前时间推算，进页面就能直接查「现在/下一节」。
    _section = _currentSection();
  }

  /// 后台挂一夜再打开：日期变了就刷新默认条件与「今天」。
  /// 用户自己改过条件的（比如特意查明天），不要覆盖他的选择。
  void _onDayChanged() {
    if (!mounted) return;
    if (_filtersTouched || _status == _QueryStatus.loading) {
      setState(() {});
      return;
    }
    setState(() {
      _resetToNow();
      _rooms = const [];
      _buildingFilter = null;
      _includeUnavailable = false;
      _status = CourseRepository.instance.isBound
          ? _QueryStatus.idle
          : _QueryStatus.needLogin;
    });
  }

  /// 按当前时间推算「现在/下一节」：命中正在上的节次 → 该节；
  /// 处在课间 → 下一节；都已过 → 最后一节。
  int _currentSection() {
    final now = DateTime.now();
    final minutes = now.hour * 60 + now.minute;
    final times = ScheduleSettings.instance.sectionTimes;
    for (var i = 0; i < times.length; i++) {
      // 还没到这一节的结束时间：要么正在上，要么是下一节。
      if (minutes <= _toMinutes(times[i].end)) return i + 1;
    }
    return kSectionCount;
  }

  /// `HH:mm` → 当天第几分钟，用于和「现在」的小时分钟比较。
  int _toMinutes(String hhmm) {
    final p = hhmm.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  /// 当前选中校区的短名（结果标题会拼成「啬园校区」）
  String get _campusLabel {
    for (final option in _campusOptions) {
      if (option.id == _campusId) return option.label;
    }
    return _campusOptions.first.label;
  }

  // ---------------------------------------------------------------------------
  // 查询条件变更（任一条件变化都要让旧结果失效）
  // ---------------------------------------------------------------------------

  /// 任一查询条件变化：作废进行中的请求，清空上一次结果并回到 idle，
  /// 避免结果和当前条件对不上；未绑定账号时保持「先登录」提示。
  void _onFilterChanged() {
    // 用户动过条件：跨天时不再自动重置成今天。
    _filtersTouched = true;
    // 旧请求晚到时靠序号丢弃，不能让它把 idle 又改回 success / error。
    _requestSeq++;
    setState(() {
      _status = CourseRepository.instance.isBound
          ? _QueryStatus.idle
          : _QueryStatus.needLogin;
      _rooms = const [];
      // 结果区的前端筛选跟着结果一起清掉，下次结果从默认状态开始。
      _buildingFilter = null;
      _includeUnavailable = false;
      _errorText = '';
      _retryable = false;
      _needsRelogin = false;
    });
  }

  void _changeWeek(int delta) {
    final next = (_week + delta)
        .clamp(1, ScheduleSettings.instance.semester.totalWeeks)
        .toInt();
    if (next == _week) return;
    _week = next;
    _onFilterChanged();
  }

  void _selectCampus(String? id) {
    if (id == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('校区 ID 待确认')));
      return;
    }
    if (id == _campusId) return;
    _campusId = id;
    _onFilterChanged();
  }

  void _selectWeekday(int day) {
    if (day == _weekday) return;
    _weekday = day;
    _onFilterChanged();
  }

  void _selectSection(int section) {
    if (section == _section) return;
    _section = section;
    _onFilterChanged();
  }

  // ---------------------------------------------------------------------------
  // 结果区前端筛选（只改本地显示，不发请求）
  // ---------------------------------------------------------------------------

  /// 切换「教学楼」筛选；[building] 为 null 表示「全部」。
  void _selectBuilding(String? building) {
    if (building == _buildingFilter) return;
    setState(() => _buildingFilter = building);
  }

  /// 切换「包含不可用」开关。
  void _toggleIncludeUnavailable() {
    setState(() => _includeUnavailable = !_includeUnavailable);
  }

  /// 本次结果里出现过的教学楼（按首次出现顺序去重，跳过空楼名）。
  List<String> get _buildings {
    final seen = <String>{};
    final result = <String>[];
    for (final room in _rooms) {
      final name = room.buildingName.trim();
      if (name.isEmpty || !seen.add(name)) continue;
      result.add(name);
    }
    return result;
  }

  /// 结果区当前可见的房间：先按「教学楼」筛，再按「包含不可用」筛。
  List<NtuEmptyRoomItem> get _visibleRooms {
    final building = _buildingFilter;
    return [
      for (final room in _rooms)
        if ((building == null || room.buildingName.trim() == building) &&
            (_includeUnavailable || !_isUnavailableRoom(room)))
          room,
    ];
  }

  /// 当前教学楼范围内、因「不可用」被隐藏的间数（开关打开后为 0）。
  int get _hiddenUnavailableCount {
    if (_includeUnavailable) return 0;
    final building = _buildingFilter;
    var count = 0;
    for (final room in _rooms) {
      if (building != null && room.buildingName.trim() != building) continue;
      if (_isUnavailableRoom(room)) count++;
    }
    return count;
  }

  // ---------------------------------------------------------------------------
  // 查询 / 登录 / 错误
  // ---------------------------------------------------------------------------

  Future<void> _query() async {
    if (_status == _QueryStatus.loading) return;

    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      setState(() {
        _status = _QueryStatus.needLogin;
        _rooms = const [];
        _buildingFilter = null;
        _includeUnavailable = false;
      });
      return;
    }

    // 先快照本次参数：请求期间再改 chip 不影响本次结果和标题。
    final week = _week;
    final weekday = _weekday;
    final section = _section;
    final campusId = _campusId;
    final summary = '$_campusLabel校区 · '
        '第 $week 周 周${kWeekdayNames[weekday - 1]} 第 $section 节';
    final seq = ++_requestSeq;

    setState(() {
      _status = _QueryStatus.loading;
      _rooms = const [];
      // 每次新结果都从默认筛选开始：不默认显示不可用、教学楼为「全部」。
      _buildingFilter = null;
      _includeUnavailable = false;
      _errorText = '';
      _retryable = false;
      _needsRelogin = false;
      _resultSummary = summary;
    });

    try {
      final rooms = await repo.emptyRooms(
        week: week,
        weekday: weekday,
        section: section,
        campusId: campusId,
      );
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _rooms = rooms;
        _status = _QueryStatus.success;
      });
    } on NtuAuthExpiredException {
      _showError(seq, '登录已过期，请重新登录', needsRelogin: true);
    } on NtuPermissionException {
      _showError(seq, '这个账号没有空教室权限');
    } catch (error) {
      // 网络 / 超时 / 协议错误：原样带出信息，方便用户和排查。
      _showError(seq, error.toString(), retryable: true);
    }
  }

  /// 未绑定 / 登录过期时都走这里：登录成功后顺手把当前条件查一次。
  Future<void> _openLogin() async {
    final logged = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
    if (!mounted) return;
    if (logged != true && !CourseRepository.instance.isBound) return;
    setState(() => _status = _QueryStatus.idle);
    await _query();
  }

  /// 错误态统一入口：序号对不上的过期请求直接丢弃。
  void _showError(
    int seq,
    String message, {
    bool retryable = false,
    bool needsRelogin = false,
  }) {
    if (!mounted || seq != _requestSeq) return;
    setState(() {
      _status = _QueryStatus.error;
      _errorText = message;
      _retryable = retryable;
      _needsRelogin = needsRelogin;
      _rooms = const [];
      _buildingFilter = null;
      _includeUnavailable = false;
    });
  }

  // ---------------------------------------------------------------------------
  // 页面骨架
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final background = isDark ? AppColors.darkBg : AppColors.lightBg;

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          color: ink,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text('空教室',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink)),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                children: [
                  _buildFilterCard(isDark, ink, sub),
                  ..._buildResult(isDark, sub),
                ],
              ),
            ),
            // 未绑定时不显示查询按钮，整页只留「去登录」。
            if (_status != _QueryStatus.needLogin) _buildQueryBar(),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 筛选区
  // ---------------------------------------------------------------------------

  Widget _buildFilterCard(bool isDark, Color ink, Color sub) {
    Widget chips(List<Widget> children) =>
        Wrap(spacing: 6, runSpacing: 6, children: children);

    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      child: Column(
        children: [
          _filterRow('校区', sub, chips([
            for (final option in _campusOptions)
              _SelectChip(
                label: option.label,
                selected: option.id != null && option.id == _campusId,
                enabled: option.id != null,
                isDark: isDark,
                onTap: () => _selectCampus(option.id),
              ),
          ])),
          _filterRow('周次', sub, _buildWeekStepper(isDark, ink, sub)),
          _filterRow('星期', sub, chips([
            for (int day = 1; day <= 7; day++)
              _SelectChip(
                label: '周${kWeekdayNames[day - 1]}',
                selected: day == _weekday,
                isDark: isDark,
                onTap: () => _selectWeekday(day),
              ),
          ])),
          _filterRow('节次', sub, chips([
            for (int section = 1; section <= kSectionCount; section++)
              _SelectChip(
                label: '$section',
                selected: section == _section,
                isDark: isDark,
                onTap: () => _selectSection(section),
              ),
          ])),
        ],
      ),
    );
  }

  /// 筛选卡片里的一行：左侧固定宽度标签，右侧自适应内容。
  Widget _filterRow(String label, Color sub, Widget child) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            // 40 而不是 36：结果区的「教学楼」是 3 个字，避免贴着换行。
            width: 40,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(label, style: TextStyle(fontSize: 12, color: sub)),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _buildWeekStepper(bool isDark, Color ink, Color sub) {
    final totalWeeks = ScheduleSettings.instance.semester.totalWeeks;
    return Row(
      children: [
        _RoundIconButton(
          icon: Icons.remove,
          isDark: isDark,
          onTap: _week > 1 ? () => _changeWeek(-1) : null,
        ),
        const SizedBox(width: 10),
        Text('第 $_week 周',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: ink)),
        const SizedBox(width: 10),
        _RoundIconButton(
          icon: Icons.add,
          isDark: isDark,
          onTap: _week < totalWeeks ? () => _changeWeek(1) : null,
        ),
        const SizedBox(width: 10),
        Text('共 $totalWeeks 周', style: TextStyle(fontSize: 11, color: sub)),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 结果区（按状态机返回 widget 列表，直接铺进 ListView）
  // ---------------------------------------------------------------------------

  List<Widget> _buildResult(bool isDark, Color sub) {
    return switch (_status) {
      _QueryStatus.needLogin => [
          _buildStatePanel(
            icon: Icons.lock_outline,
            iconColor: AppColors.blue,
            message: '先登录教务系统才能查空教室',
            sub: sub,
            action: FilledButton(
              onPressed: _openLogin,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.blue,
                foregroundColor: Colors.white,
                minimumSize: const Size(132, 42),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('去登录'),
            ),
          ),
        ],
      _QueryStatus.idle => [
          _buildStatePanel(
            icon: Icons.event_available_outlined,
            iconColor: sub,
            message: '选好校区、周次、星期和节次后\n点下方「查询空教室」',
            sub: sub,
          ),
        ],
      _QueryStatus.loading => [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 52),
            child: Column(
              children: [
                const SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: AppColors.blue,
                  ),
                ),
                const SizedBox(height: 14),
                Text('查询中…', style: TextStyle(fontSize: 13, color: sub)),
              ],
            ),
          ),
        ],
      _QueryStatus.error => [
          _buildStatePanel(
            icon: Icons.error_outline,
            iconColor: AppColors.red,
            message: _errorText,
            sub: sub,
            action: _needsRelogin
                ? _outlineAction('重新登录', _openLogin)
                : _retryable
                    ? _outlineAction('重试', _query)
                    : null,
          ),
        ],
      _QueryStatus.success => _buildSuccessResult(isDark, sub),
    };
  }

  /// 查询成功后的结果区：统计 + 教学楼 chips + 卡片。
  List<Widget> _buildSuccessResult(bool isDark, Color sub) {
    // 完全没数据：保持原来的空结果提示。
    if (_rooms.isEmpty) {
      return [
        _buildStatePanel(
          icon: Icons.meeting_room_outlined,
          iconColor: sub,
          message: '这个时段没有空教室，换个节次试试',
          sub: sub,
        ),
      ];
    }

    final visibleRooms = _visibleRooms;
    final buildings = _buildings;
    final hiddenCount = _hiddenUnavailableCount;

    return [
      _buildStatsRow(isDark, sub, visibleRooms.length, hiddenCount),
      if (buildings.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: _filterRow('教学楼', sub, _buildBuildingChips(isDark, buildings)),
        ),
        const SizedBox(height: 2),
      ],
      if (visibleRooms.isEmpty)
        _buildStatePanel(
          icon: Icons.filter_alt_off_outlined,
          iconColor: sub,
          // 过滤前其实有数据：提示可能是「不可用」被藏了；已经打开开关就是楼选窄了。
          message: _includeUnavailable
              ? '这个筛选条件下没有教室，换个教学楼或节次试试'
              : '这个时段没有可用的空教室（试试打开「包含不可用」）',
          sub: sub,
        )
      else
        for (final room in visibleRooms) _RoomCard(item: room),
    ];
  }

  /// 结果区顶部的统计行：`找到 N 间 · 校区 · 第 X 周 周Y 第 Z 节`
  /// （过滤了不可用时补「已隐藏 M 间不可用」），右侧是「包含不可用」开关。
  Widget _buildStatsRow(bool isDark, Color sub, int count, int hiddenCount) {
    final text = hiddenCount > 0
        ? '找到 $count 间 · $_resultSummary（已隐藏 $hiddenCount 间不可用）'
        : '找到 $count 间 · $_resultSummary';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12, color: sub)),
          ),
          const SizedBox(width: 8),
          _SelectChip(
            label: '包含不可用',
            selected: _includeUnavailable,
            isDark: isDark,
            onTap: _toggleIncludeUnavailable,
          ),
        ],
      ),
    );
  }

  /// 结果区「教学楼」chips：「全部」+ 本次结果里出现过的楼（纯前端过滤）。
  Widget _buildBuildingChips(bool isDark, List<String> buildings) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _SelectChip(
          label: '全部',
          selected: _buildingFilter == null,
          isDark: isDark,
          onTap: () => _selectBuilding(null),
        ),
        for (final building in buildings)
          _SelectChip(
            label: building,
            selected: _buildingFilter == building,
            isDark: isDark,
            onTap: () => _selectBuilding(building),
          ),
      ],
    );
  }

  /// 居中提示面板：未绑定 / 初始 / 空结果 / 出错共用。
  Widget _buildStatePanel({
    required IconData icon,
    required Color iconColor,
    required String message,
    required Color sub,
    Widget? action,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 44),
      child: Column(
        children: [
          Icon(icon, size: 38, color: iconColor),
          const SizedBox(height: 14),
          Text(message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.5, color: sub)),
          if (action != null) ...[const SizedBox(height: 18), action],
        ],
      ),
    );
  }

  /// 提示面板里的描边按钮（重试 / 重新登录共用一套样式）。
  Widget _outlineAction(String label, VoidCallback onPressed) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.blue,
        side: const BorderSide(color: AppColors.blue),
        minimumSize: const Size(112, 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(label),
    );
  }

  // ---------------------------------------------------------------------------
  // 底部查询按钮（loading 时按钮里转圈，并挡住重复点击）
  // ---------------------------------------------------------------------------

  Widget _buildQueryBar() {
    final loading = _status == _QueryStatus.loading;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: SizedBox(
        width: double.infinity,
        height: 46,
        child: FilledButton(
          // busy（loading）时禁用，避免重复请求。
          onPressed: loading ? null : _query,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.blue,
            foregroundColor: Colors.white,
            disabledBackgroundColor: AppColors.blue,
            disabledForegroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text(
                  '查询空教室',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 私有小组件
// -----------------------------------------------------------------------------

/// 筛选 chip：选中蓝底白字；[enabled] 为 false 时显示为灰色但依然可点
/// （用于「启秀 / 钟秀」这种 ID 待确认的校区，点了要弹提示）。
class _SelectChip extends StatelessWidget {
  const _SelectChip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.isDark,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool isDark;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final Color background;
    final Color border;
    final Color foreground;
    if (selected) {
      background = AppColors.blue;
      border = AppColors.blue;
      foreground = Colors.white;
    } else if (enabled) {
      background = isDark ? AppColors.darkBg : const Color(0xFFF2F3F5);
      border = isDark ? AppColors.darkLine : AppColors.lightLine;
      foreground = isDark ? AppColors.darkInk : const Color(0xFF5C6370);
    } else {
      background = Colors.transparent;
      border = isDark ? AppColors.darkLine : AppColors.lightLine;
      foreground = isDark ? AppColors.darkSub : AppColors.lightSub;
    }

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: border),
        ),
        child: Text(label,
            style: TextStyle(
              fontSize: 12,
              color: foreground,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            )),
      ),
    );
  }
}

/// 周次步进器两侧的圆形小按钮；[onTap] 为 null 表示到头了（灰掉且不可点）。
class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final bool isDark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    return Material(
      color: isDark ? AppColors.darkBg : const Color(0xFFF2F3F5),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 26,
          height: 26,
          child: Icon(icon, size: 16, color: onTap == null ? sub : ink),
        ),
      ),
    );
  }
}

/// 一间空教室的卡片：楼名 + 教室名、座位数、备注、右侧状态 pill。
class _RoomCard extends StatelessWidget {
  const _RoomCard({required this.item});

  final NtuEmptyRoomItem item;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final note = item.note.trim();
    // 和默认过滤用同一套判定：显示「不可借用」的卡片，就是默认被隐藏的那批。
    final unavailable = _isUnavailableRoom(item);
    final pillColor = unavailable
        ? (isDark ? AppColors.darkSub : AppColors.lightSub)
        : (isDark ? const Color(0xFF4ADE80) : AppColors.green);

    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_title,
                    style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: ink)),
                const SizedBox(height: 3),
                Text('可容纳 ${item.seats} 人 · 空闲座位 ${item.freeSeats}',
                    style: TextStyle(fontSize: 11.5, color: sub)),
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: AppColors.red)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: pillColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              unavailable ? '不可借用' : '空闲',
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: pillColor),
            ),
          ),
        ],
      ),
    );
  }

  /// 主标题：`教学8号楼 JX08-205`；缺一个字段时只显示有的那个。
  String get _title {
    final building = item.buildingName.trim();
    final room = item.roomName.trim();
    if (building.isEmpty) return room.isEmpty ? '未知教室' : room;
    if (room.isEmpty) return building;
    return '$building $room';
  }
}
