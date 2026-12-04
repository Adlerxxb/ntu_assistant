import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/course_repository.dart';
import '../../schools/ntu/ntu_api.dart';
import '../../schools/ntu/study_models.dart';
import '../auth/login_page.dart';
import 'grade_stats.dart';

/// 分数分布里 60-69 段的橙色：主题 token 只有蓝 / 红 / 绿，暖色单独放一个常量。
const Color _kOrange = Color(0xFFF5A524);

/// 「学习」Tab 的两个分段：成绩 / 考试。
enum _StudySegment { grade, exam }

/// 单个分段的状态机：加载中 / 有数据 / 空结果 / 出错 / 未登录。
///
/// 空列表单独归到 [empty]（而不是 success + 空列表），UI 直接按状态出空态文案，
/// 不用在每个分支里再判断一次 `isEmpty`。
enum _StudyStatus { loading, success, empty, error, needLogin }

/// 一个分段自己的数据和请求状态。
///
/// 成绩、考试两段各维护一份：切换分段时互不覆盖；某段请求晚到时靠
/// [requestSeq] 丢弃，不会把另一段刚拿到的结果改掉。
class _SegmentState<T> {
  _StudyStatus status = _StudyStatus.loading;
  List<T> items = <T>[];
  String errorText = '';
  bool retryable = false;
  bool needsRelogin = false;

  /// 是否有请求在飞：挡住重复点击 / 下拉刷新叠请求。
  bool loading = false;

  /// 请求序号：只认最后一次请求，旧请求晚到不覆盖新结果。
  int requestSeq = 0;

  /// 回到「还没加载」的初始态（登录成功 / 换账号后重新拉数据时用）。
  void resetToLoading() {
    requestSeq++;
    status = _StudyStatus.loading;
    items = <T>[];
    errorText = '';
    retryable = false;
    needsRelogin = false;
    loading = false;
  }

  /// 未登录 / 已解绑：清空数据并进入登录提示态，同时作废在飞的请求。
  void markNeedLogin() {
    requestSeq++;
    status = _StudyStatus.needLogin;
    items = <T>[];
    errorText = '';
    retryable = false;
    needsRelogin = false;
    loading = false;
  }

  /// 清空旧数据（保留状态）。
  void clearItems() {
    items = <T>[];
  }
}

/// 「学习」Tab：成绩 / 考试查询。
///
/// 作为 [IndexedStack] 里的一页使用，**不套 Scaffold**；数据来自
/// [CourseRepository.fetchGrades] / [CourseRepository.fetchExams]（内存缓存）。
class StudyPage extends StatefulWidget {
  const StudyPage({super.key});

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  _StudySegment _segment = _StudySegment.grade;

  /// 成绩视图里选中的学期；null 表示「全部」。刷新后该学期不存在时自动回退。
  String? _gradeTerm;

  final _SegmentState<NtuGradeItem> _gradeState = _SegmentState<NtuGradeItem>();
  final _SegmentState<NtuExamItem> _examState = _SegmentState<NtuExamItem>();

  /// 上一次看到的绑定状态：监听仓库时只在「未登录 ⇄ 已登录」切换时动手，
  /// 课表同步等无关通知不会触发重新加载。
  bool _wasBound = false;

  @override
  void initState() {
    super.initState();
    final repo = CourseRepository.instance;
    _wasBound = repo.isBound;
    repo.addListener(_onRepositoryChanged);
    if (repo.isBound) {
      // 首帧之后再发请求：initState 里不需要 setState，请求时序也更好排查。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadCurrent(force: false);
      });
    } else {
      _gradeState.markNeedLogin();
      _examState.markNeedLogin();
    }
  }

  @override
  void dispose() {
    CourseRepository.instance.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  bool get _isGrade => _segment == _StudySegment.grade;

  /// 当前分段的状态（只用来读 status / errorText，具体列表按分段各取各的）。
  _SegmentState<dynamic> get _activeState =>
      _segment == _StudySegment.grade ? _gradeState : _examState;

  // ---------------------------------------------------------------------------
  // 登录态同步
  // ---------------------------------------------------------------------------

  /// 仓库的登录态变化：解绑时回到登录提示；在别的页面登录成功后自动补加载。
  void _onRepositoryChanged() {
    if (!mounted) return;
    final bound = CourseRepository.instance.isBound;
    if (bound == _wasBound) return;
    _wasBound = bound;

    if (!bound) {
      setState(() {
        _gradeState.markNeedLogin();
        _examState.markNeedLogin();
      });
      return;
    }
    // 未登录 → 已登录（可能刚在「我的」页登录成功）：当前分段补加载一次。
    if (_activeState.status == _StudyStatus.needLogin) {
      _loadCurrent(force: false);
    }
  }

  // ---------------------------------------------------------------------------
  // 请求
  // ---------------------------------------------------------------------------

  Future<void> _loadCurrent({bool force = false}) {
    return switch (_segment) {
      _StudySegment.grade => _loadGrades(force: force),
      _StudySegment.exam => _loadExams(force: force),
    };
  }

  Future<void> _loadGrades({bool force = false}) async {
    final state = _gradeState;
    if (state.loading) return;

    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      setState(() => state.markNeedLogin());
      return;
    }

    final seq = ++state.requestSeq;
    // 已有数据时（下拉刷新）保留旧列表，让 RefreshIndicator 自己转圈，
    // 避免刷新瞬间列表闪成空白；首次加载 / 重试则显示整页 loading。
    final hasContent = state.status == _StudyStatus.success ||
        state.status == _StudyStatus.empty;
    setState(() {
      state.loading = true;
      state.errorText = '';
      state.retryable = false;
      state.needsRelogin = false;
      if (!hasContent) {
        state.status = _StudyStatus.loading;
        state.clearItems();
      }
    });

    try {
      final grades = await repo.fetchGrades(force: force);
      if (!mounted || seq != state.requestSeq) return;
      setState(() {
        state.loading = false;
        state.items = grades;
        state.status =
            grades.isEmpty ? _StudyStatus.empty : _StudyStatus.success;
      });
    } on NtuAuthExpiredException {
      _fail(state, seq, '登录已过期，请重新登录', needsRelogin: true);
    } on NtuPermissionException {
      _fail(state, seq, '这个账号没有查成绩/考试的权限');
    } catch (error) {
      _fail(state, seq, error.toString(), retryable: true);
    }
  }

  Future<void> _loadExams({bool force = false}) async {
    final state = _examState;
    if (state.loading) return;

    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      setState(() => state.markNeedLogin());
      return;
    }

    final seq = ++state.requestSeq;
    final hasContent = state.status == _StudyStatus.success ||
        state.status == _StudyStatus.empty;
    setState(() {
      state.loading = true;
      state.errorText = '';
      state.retryable = false;
      state.needsRelogin = false;
      if (!hasContent) {
        state.status = _StudyStatus.loading;
        state.clearItems();
      }
    });

    try {
      final exams = await repo.fetchExams(force: force);
      if (!mounted || seq != state.requestSeq) return;
      setState(() {
        state.loading = false;
        state.items = exams;
        state.status =
            exams.isEmpty ? _StudyStatus.empty : _StudyStatus.success;
      });
    } on NtuAuthExpiredException {
      _fail(state, seq, '登录已过期，请重新登录', needsRelogin: true);
    } on NtuPermissionException {
      _fail(state, seq, '这个账号没有查成绩/考试的权限');
    } catch (error) {
      _fail(state, seq, error.toString(), retryable: true);
    }
  }

  /// 统一错误态入口：序号对不上的过期请求直接丢弃。
  void _fail<T>(
    _SegmentState<T> state,
    int seq,
    String message, {
    bool retryable = false,
    bool needsRelogin = false,
  }) {
    if (!mounted || seq != state.requestSeq) return;
    setState(() {
      state.loading = false;
      state.status = _StudyStatus.error;
      state.errorText = message;
      state.retryable = retryable;
      state.needsRelogin = needsRelogin;
      state.clearItems();
    });
  }

  /// 去登录 / 重新登录：登录成功后自动把当前分段的数据拉一次。
  ///
  /// [forceRelogin] 用于「登录已过期」：此时仓库的 `isBound` 还是 true（旧会话
  /// 只是失效、没有释放），必须先强制走一次登录页换新 Cookie，不能直接重试。
  Future<void> _openLogin({bool forceRelogin = false}) async {
    final repo = CourseRepository.instance;
    if (forceRelogin || !repo.isBound) {
      final logged = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const LoginPage()),
      );
      if (!mounted) return;
      // 用户取消：保持原来的「未登录 / 登录已过期」提示，不白跑一次请求。
      if (logged != true && !repo.isBound) return;
      if (logged != true && forceRelogin) return;
    }

    final active = _activeState;
    // 登录监听器可能已经在绑定成功时用新会话发起过请求：等它自然结束，不叠请求。
    if (active.loading) return;
    // 监听器已经把当前分段拉出新数据了：不重复请求，只把另一段作废。
    final hasFreshData = active.status == _StudyStatus.success ||
        active.status == _StudyStatus.empty;

    setState(() {
      if (!hasFreshData) active.resetToLoading();
      // 另一段可能是「未登录 / 登录过期 / 上一个账号」的旧状态，一并作废，
      // 切过去时再按需加载。
      if (_segment == _StudySegment.grade) {
        _examState.resetToLoading();
      } else {
        _gradeState.resetToLoading();
      }
    });
    if (!hasFreshData) await _loadCurrent(force: true);
  }

  // ---------------------------------------------------------------------------
  // 分段切换
  // ---------------------------------------------------------------------------

  void _onSegmentChanged(_StudySegment next) {
    if (next == _segment) return;
    setState(() => _segment = next);

    if (!CourseRepository.instance.isBound) {
      if (_activeState.status != _StudyStatus.needLogin) {
        setState(() => _activeState.markNeedLogin());
      }
      return;
    }

    // 该分段还没加载过（初始 loading 但没有请求在飞）或停在登录提示 → 补加载；
    // 已经有数据的分段直接显示缓存，不重复请求。
    final state = _activeState;
    if (!state.loading &&
        (state.status == _StudyStatus.loading ||
            state.status == _StudyStatus.needLogin)) {
      _loadCurrent(force: false);
    }
  }

  // ---------------------------------------------------------------------------
  // 构建
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Text(
              '学习',
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                color: ink,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
            child: _SegmentControl(
              segment: _segment,
              isDark: isDark,
              onChanged: _onSegmentChanged,
            ),
          ),
          Expanded(child: _buildBody(ink, sub)),
        ],
      ),
    );
  }

  Widget _buildBody(Color ink, Color sub) {
    final state = _activeState;
    return switch (state.status) {
      _StudyStatus.loading => _buildLoading(sub),
      _StudyStatus.needLogin => _centeredPanel(
          _buildStatePanel(
            icon: Icons.lock_outline,
            iconColor: AppColors.blue,
            message: _isGrade ? '先登录教务系统才能看成绩' : '先登录教务系统才能看考试安排',
            sub: sub,
            action: _filledAction('去登录', () => _openLogin()),
          ),
        ),
      _StudyStatus.error => _centeredPanel(
          _buildStatePanel(
            icon: Icons.error_outline,
            iconColor: AppColors.red,
            message: state.errorText,
            sub: sub,
            action: state.needsRelogin
                ? _outlineAction(
                    '重新登录',
                    () => _openLogin(forceRelogin: true),
                  )
                : state.retryable
                    ? _outlineAction('重试', () => _loadCurrent(force: true))
                    : null,
          ),
        ),
      _StudyStatus.empty => _refreshable([
          const SizedBox(height: 60),
          _buildStatePanel(
            icon: _isGrade
                ? Icons.receipt_long_outlined
                : Icons.event_busy_outlined,
            iconColor: sub,
            message: _isGrade ? '本学期还没有成绩' : '本学期还没有排考',
            sub: sub,
          ),
        ]),
      _StudyStatus.success => _buildSuccess(ink),
    };
  }

  Widget _buildSuccess(Color ink) {
    return switch (_segment) {
      _StudySegment.grade => _buildGradeList(ink),
      _StudySegment.exam => _buildExamList(),
    };
  }

  /// 成绩视图：学期 chips（有多个学期时才出现）+ 统计卡 + 分数分布 + 课程列表。
  ///
  /// 选中学期后只对筛选后的列表重算 [GradeStats]，列表也只显示该学期。
  Widget _buildGradeList(Color ink) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    final all = _gradeState.items;
    final terms = _termsOf(all);
    // 刷新后选中的学期可能已经不存在：回退到「全部」，避免列表变空。
    // 先用局部变量接住：可变字段不会被类型提升，直接传给 contains 会类型不符。
    final selectedTerm = _gradeTerm;
    final activeTerm = selectedTerm != null && terms.contains(selectedTerm)
        ? selectedTerm
        : null;
    final grades = activeTerm == null
        ? all
        : all.where((grade) => grade.term.trim() == activeTerm).toList();
    final stats = GradeStats.fromGrades(grades);

    return _refreshable([
      if (terms.length > 1)
        _buildTermChips(
          terms: terms,
          activeTerm: activeTerm,
          isDark: isDark,
          sub: sub,
        ),
      _buildStatsCard(stats: stats, ink: ink, sub: sub, isDark: isDark),
      _buildScoreDistribution(stats: stats, ink: ink, sub: sub, isDark: isDark),
      for (final grade in grades) _GradeCard(item: grade),
    ]);
  }

  /// 收集非空学期，按出现顺序去重；一个学期都没有时返回空列表（不显示 chips）。
  List<String> _termsOf(List<NtuGradeItem> grades) {
    final terms = <String>[];
    for (final grade in grades) {
      final term = grade.term.trim();
      if (term.isNotEmpty && !terms.contains(term)) terms.add(term);
    }
    return terms;
  }

  /// 学期筛选：`全部` + 各学期，横向可滚动，选中项蓝底白字。
  Widget _buildTermChips({
    required List<String> terms,
    required String? activeTerm,
    required bool isDark,
    required Color sub,
  }) {
    Widget chip(String label, bool selected, VoidCallback onTap) {
      final line = isDark ? AppColors.darkLine : AppColors.lightLine;
      final card = isDark ? AppColors.darkCard : AppColors.lightCard;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.blue : card,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: selected ? AppColors.blue : line),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? Colors.white : sub,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            chip('全部', activeTerm == null, () => _onTermChanged(null)),
            for (final term in terms)
              chip(term, activeTerm == term, () => _onTermChanged(term)),
          ],
        ),
      ),
    );
  }

  void _onTermChanged(String? term) {
    if (_gradeTerm == term) return;
    setState(() => _gradeTerm = term);
  }

  /// 顶部统计卡：平均绩点大字 + 已获/总学分 + 加权平均分 + 门数/不及格提示。
  Widget _buildStatsCard({
    required GradeStats stats,
    required Color ink,
    required Color sub,
    required bool isDark,
  }) {
    final line = isDark ? AppColors.darkLine : AppColors.lightLine;
    final gpaText = stats.hasGpa ? stats.weightedGpa.toStringAsFixed(2) : '--';
    // 全都没有正学分时加权平均分算不出来，显示占位符而不是 0。
    final scoreText =
        stats.weightedScore > 0 ? stats.weightedScore.toStringAsFixed(1) : '--';

    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    gpaText,
                    style: TextStyle(
                      fontSize: 32,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                      color: stats.hasGpa ? AppColors.blue : sub,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text('平均绩点', style: TextStyle(fontSize: 11.5, color: sub)),
                ],
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: _buildStatItem(
                        label: '已获学分 / 总学分',
                        value:
                            '${_formatNumber(stats.earnedCredits)} / ${_formatNumber(stats.totalCredits)}',
                        ink: ink,
                        sub: sub,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildStatItem(
                        label: '加权平均分',
                        value: scoreText,
                        ink: ink,
                        sub: sub,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(height: 1, color: line),
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '共 ${stats.courseCount} 门'),
                const TextSpan(text: ' · '),
                TextSpan(
                  text: '不及格 ${stats.failedCount} 门',
                  style: stats.failedCount > 0
                      ? const TextStyle(
                          color: AppColors.red,
                          fontWeight: FontWeight.w700,
                        )
                      : null,
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
          if (stats.failedCount > 0) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.red.withValues(alpha: isDark ? 0.16 : 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '有 ${stats.failedCount} 门不及格'
                '（共 ${_formatNumber(stats.failedCredits)} 学分），注意重修补考',
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: AppColors.red,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 统计卡右侧的一个小项：数值在上、标签在下。
  Widget _buildStatItem({
    required String label,
    required String value,
    required Color ink,
    required Color sub,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: ink,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          // 标签比数值长（`已获学分 / 总学分`），字号压到 10.5 才放得下两列。
          style: TextStyle(fontSize: 10.5, color: sub),
        ),
      ],
    );
  }

  /// 分数分布：5 段横向条形，按本段门数 / 最大门数填长度。
  Widget _buildScoreDistribution({
    required GradeStats stats,
    required Color ink,
    required Color sub,
    required bool isDark,
  }) {
    var maxCount = 0;
    for (final bin in stats.bins) {
      if (bin.count > maxCount) maxCount = bin.count;
    }

    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '分数分布',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: 8),
          ..._buildDistributionBody(stats, maxCount, sub, isDark),
        ],
      ),
    );
  }

  /// 分布卡片内容：没有可统计的成绩时给一句占位，否则 5 行条形。
  List<Widget> _buildDistributionBody(
    GradeStats stats,
    int maxCount,
    Color sub,
    bool isDark,
  ) {
    if (maxCount == 0) {
      return [
        Text(
          '暂无成绩分布',
          style: TextStyle(fontSize: 11.5, color: sub),
        ),
      ];
    }
    return [
      for (var i = 0; i < stats.bins.length; i++)
        _buildGradeBinRow(
          bin: stats.bins[i],
          ratio: stats.bins[i].count / maxCount,
          color: _gradeBinColor(i),
          sub: sub,
          isDark: isDark,
        ),
    ];
  }

  /// 一段分布条形：`标签` + 圆角进度条 + `N 门`，整行高度约 22。
  Widget _buildGradeBinRow({
    required GradeBin bin,
    required double ratio,
    required Color color,
    required Color sub,
    required bool isDark,
  }) {
    final track = isDark ? AppColors.darkLine : AppColors.lightLine;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            child: Text(
              bin.label,
              style: TextStyle(fontSize: 11, color: sub),
            ),
          ),
          Expanded(
            child: Container(
              height: 10,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: track,
                borderRadius: BorderRadius.circular(99),
              ),
              child: ratio <= 0
                  ? const SizedBox.shrink()
                  : FractionallySizedBox(
                      widthFactor: ratio,
                      child: Container(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 40,
            child: Text(
              '${bin.count} 门',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: sub,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 分布条颜色：90+ 绿、80s 蓝、70s 浅蓝、60s 橙、<60 红。
  Color _gradeBinColor(int index) {
    switch (index) {
      case 0:
        return AppColors.green;
      case 1:
        return AppColors.blue;
      case 2:
        return AppColors.blue.withValues(alpha: 0.65);
      case 3:
        return _kOrange;
      default:
        return AppColors.red;
    }
  }

  /// 学分数值格式化：整数不带小数点（`12`），有小数保留一位（`12.5`）。
  String _formatNumber(double value) {
    if ((value - value.roundToDouble()).abs() < 0.001) {
      return '${value.round()}';
    }
    return value.toStringAsFixed(1);
  }

  Widget _buildExamList() {
    return _refreshable([
      for (final exam in _examState.items) _ExamCard(item: exam),
    ]);
  }

  // ---------------------------------------------------------------------------
  // 通用小部件
  // ---------------------------------------------------------------------------

  /// 下拉刷新容器：空态 / 成功态都用它，内容不满一屏也能下拉。
  Widget _refreshable(List<Widget> children) {
    return RefreshIndicator(
      color: AppColors.blue,
      onRefresh: () => _loadCurrent(force: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        physics: const AlwaysScrollableScrollPhysics(),
        children: children,
      ),
    );
  }

  Widget _buildLoading(Color sub) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
          Text('加载中…', style: TextStyle(fontSize: 13, color: sub)),
        ],
      ),
    );
  }

  /// 整页居中的提示（未登录 / 出错），内容超高时可滚动。
  Widget _centeredPanel(Widget panel) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 40, 20, 40),
        child: panel,
      ),
    );
  }

  /// 居中提示面板：未登录 / 空结果 / 出错共用。
  Widget _buildStatePanel({
    required IconData icon,
    required Color iconColor,
    required String message,
    required Color sub,
    Widget? action,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
      child: Column(
        children: [
          Icon(icon, size: 38, color: iconColor),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, height: 1.5, color: sub),
          ),
          if (action != null) ...[const SizedBox(height: 18), action],
        ],
      ),
    );
  }

  Widget _filledAction(String label, VoidCallback onPressed) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.blue,
        foregroundColor: Colors.white,
        minimumSize: const Size(132, 42),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(label),
    );
  }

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
}

// -----------------------------------------------------------------------------
// 私有小组件
// -----------------------------------------------------------------------------

/// 自绘 pill 分段控件：选中项蓝底白字，未选中透明；轨道用卡片色 + 细描边。
class _SegmentControl extends StatelessWidget {
  const _SegmentControl({
    required this.segment,
    required this.isDark,
    required this.onChanged,
  });

  final _StudySegment segment;
  final bool isDark;
  final ValueChanged<_StudySegment> onChanged;

  static const List<({_StudySegment value, String label})> _options = [
    (value: _StudySegment.grade, label: '成绩'),
    (value: _StudySegment.exam, label: '考试'),
  ];

  @override
  Widget build(BuildContext context) {
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: isDark ? AppColors.darkLine : AppColors.lightLine,
        ),
      ),
      child: Row(
        children: [
          for (final option in _options)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(option.value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  // 撑满轨道高度：选中时是一整块蓝色 pill，而不是只包住文字的胶囊。
                  height: double.infinity,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: segment == option.value
                        ? AppColors.blue
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    option.label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: segment == option.value
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: segment == option.value ? Colors.white : sub,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 一条成绩：左侧课程名 + 明细（学分 / 绩点 / 考核方式），右侧大号成绩。
class _GradeCard extends StatelessWidget {
  const _GradeCard({required this.item});

  final NtuGradeItem item;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    final courseName = item.courseName.trim();
    final meta = <String>[
      if (item.credit.isNotEmpty) '学分 ${item.credit}',
      if (item.gpa.isNotEmpty) '绩点 ${item.gpa}',
      if (item.examType.isNotEmpty) item.examType,
    ];
    final score = item.score.trim();

    return AppCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  courseName.isEmpty ? '未知课程' : courseName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    meta.join(' · '),
                    style: TextStyle(fontSize: 11.5, color: sub),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            score.isEmpty ? '—' : score,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: _scoreColor(score, ink),
            ),
          ),
        ],
      ),
    );
  }

  /// 数字成绩低于 60 / 文字写明「不及格」时标红，其余用正文色。
  Color _scoreColor(String score, Color ink) {
    if (score.isEmpty) return ink;
    final numeric = double.tryParse(score);
    if (numeric != null) return numeric < 60 ? AppColors.red : ink;
    if (score.contains('不及格') || score.contains('不合格')) return AppColors.red;
    return ink;
  }
}

/// 一条考试安排：课程名（右侧考试类型 pill）+ 时间 + 地点/座位 + 备注。
class _ExamCard extends StatelessWidget {
  const _ExamCard({required this.item});

  final NtuExamItem item;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    final courseName = item.courseName.trim();
    final examType = item.examType.trim();
    final examTime =
        item.examTime.trim().isEmpty ? '考试时间待定' : item.examTime.trim();
    final remark = item.remark.trim();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  courseName.isEmpty ? '未知课程' : courseName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              if (examType.isNotEmpty) ...[
                const SizedBox(width: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.blue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    examType,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.blue,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 7),
          _metaRow(Icons.schedule, examTime, sub),
          const SizedBox(height: 4),
          _metaRow(Icons.place_outlined, _placeText(item), sub),
          if (remark.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              remark,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppColors.red),
            ),
          ],
        ],
      ),
    );
  }

  /// `考场 · 座位 N`；缺一个就只显示有的那个。
  static String _placeText(NtuExamItem item) {
    final place = item.place.trim();
    final seat = item.seat.trim();
    if (place.isEmpty && seat.isEmpty) return '考场待定';
    if (place.isEmpty) return '座位 $seat';
    if (seat.isEmpty) return place;
    return '$place · 座位 $seat';
  }

  static Widget _metaRow(IconData icon, String text, Color sub) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 13, color: sub),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12, height: 1.35, color: sub),
          ),
        ),
      ],
    );
  }
}
