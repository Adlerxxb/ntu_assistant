import 'package:flutter/material.dart';

import '../../app/day_ticker.dart';
import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/course_repository.dart';
import '../../data/schedule_settings.dart';
import '../../schools/ntu/ntu_transport.dart';
import '../auth/login_page.dart';
import '../empty_room/empty_room_page.dart';
import 'course_search_page.dart';

// ─────────────────────────── 视觉常量 ───────────────────────────
// 颜色 / 尺寸集中在这里，后面调参只改这一段。

/// 一节课的行高（和教务系统手机版的疏密一致）
const double _kRowHeight = 60;

/// 左侧「节次 / 时间」列宽
const double _kTimeColumnWidth = 46;

/// 星期表头高度
const double _kHeaderHeight = 54;

/// 一周 7 天
const int _kDayCount = 7;

/// 课程块圆角 / 顶部色条高度
const double _kBlockRadius = 10;
const double _kBlockBarHeight = 6;

/// 课程强调色（6 色轮换，按课程名稳定哈希取色）
const List<Color> _kCourseAccents = <Color>[
  Color(0xFF4A90E2), // 蓝
  Color(0xFFF5A623), // 橙
  Color(0xFF2BB673), // 绿
  Color(0xFFE86A6A), // 红
  Color(0xFF8E7CE8), // 紫
  Color(0xFF3FBFBF), // 青
];

const List<String> _kCampuses = <String>['啬园', '启东', '启秀', '钟秀'];

/// 浅色模式
const Color _kLightLine = Color(0xFFEEF0F3);
const Color _kLightDivider = Color(0xFFE2E5EA);
const Color _kInactiveFillLight = Color(0xFFF1F2F4);
const Color _kInactiveBarLight = Color(0xFFD6DAE0);
const Color _kInactiveInkLight = Color(0xFF8B919B);

/// 深色模式
const Color _kDarkLine = Color(0xFF2A2E36);
const Color _kInactiveFillDark = Color(0xFF23262C);
const Color _kInactiveBarDark = Color(0xFF3B414A);
const Color _kInactiveInkDark = Color(0xFF9CA3AF);

/// 课程块底色 = 强调色 10%（深色模式高一点，否则在深底上糊成一片）
const double _kFillAlphaLight = 0.10;
const double _kFillAlphaDark = 0.16;

bool _isDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

Color _inkColor(BuildContext context) =>
    _isDark(context) ? AppColors.darkInk : AppColors.lightInk;

Color _subColor(BuildContext context) =>
    _isDark(context) ? AppColors.darkSub : AppColors.lightSub;

Color _lineColor(BuildContext context) =>
    _isDark(context) ? _kDarkLine : _kLightLine;

/// 「＋ 添加」圆形按钮：浅色黑底白字，深色反过来保证对比度
Color _addButtonBg(BuildContext context) =>
    _isDark(context) ? const Color(0xFFE9ECF2) : const Color(0xFF16181D);
Color _addButtonFg(BuildContext context) =>
    _isDark(context) ? const Color(0xFF0F1115) : Colors.white;

/// 课程名 → 0..5 的稳定色号（同名课程永远同一个颜色）
int _stableColorIndex(String name) {
  if (name.isEmpty) return 0;
  return name.codeUnits.fold<int>(0, (sum, code) => sum + code) %
      _kCourseAccents.length;
}

/// 地点文案：「JX09-407(D) · 启东校区」
String _placeText(CourseBlock course) {
  final parts = <String>[
    if (course.room.isNotEmpty) course.room,
    if (course.campus.isNotEmpty) '${course.campus}校区',
  ];
  return parts.isEmpty ? '未填写' : parts.join(' · ');
}

/// 把周次位掩码反解成「第1-16周」/「第1-15周（单）」这样的文案。
/// 没有位掩码的老数据退回 [CourseBlock.parity]（每周 / 单周 / 双周）。
String _weekLabel(CourseBlock course) {
  final mask = course.weekMask;
  if (mask == null) {
    return course.parity == WeekParity.odd
        ? '单周'
        : course.parity == WeekParity.even
            ? '双周'
            : '每周';
  }
  final weeks = <int>[];
  for (var week = 1;
      week <= ScheduleSettings.instance.semester.totalWeeks;
      week++) {
    if ((mask & (1 << (week - 1))) != 0) weeks.add(week);
  }
  if (weeks.isEmpty) return '未设置';

  final allOdd = weeks.every((week) => week.isOdd);
  final allEven = weeks.every((week) => week.isEven);
  final step = weeks.length > 1 && (allOdd || allEven) ? 2 : 1;
  final parts = <String>[];
  var start = weeks.first;
  var end = weeks.first;
  for (var i = 1; i < weeks.length; i++) {
    final week = weeks[i];
    if (week - end == step) {
      end = week;
    } else {
      parts.add(start == end ? '$start' : '$start-$end');
      start = week;
      end = week;
    }
  }
  parts.add(start == end ? '$start' : '$start-$end');
  final suffix = step == 2 ? (allOdd ? '（单）' : '（双）') : '';
  return '第${parts.join('、')}周$suffix';
}

/// 撞课分道：同一天按开始节次排序，贪心塞进最早空出来的道。
///
/// 关键点：先按「时间上真的交叠」把当天的课切成若干冲突簇，簇内才分道、
/// 簇内每道等分宽度。否则同一天里只要有一处撞课，后面所有不撞课的课也会
/// 被压成半宽（旧实现是按整天算 laneCount 的）。
List<_PlacedCourse> _layoutCourses(List<CourseBlock> courses) {
  final byDay = <int, List<CourseBlock>>{};
  for (final course in courses) {
    byDay.putIfAbsent(course.day, () => <CourseBlock>[]).add(course);
  }

  final placed = <_PlacedCourse>[];
  byDay.forEach((day, list) {
    list.sort((a, b) => a.startSection.compareTo(b.startSection));

    final groups = <List<CourseBlock>>[];
    var group = <CourseBlock>[];
    var groupEnd = 0;
    for (final course in list) {
      if (group.isEmpty || course.startSection <= groupEnd) {
        group.add(course);
        if (course.endSection > groupEnd) groupEnd = course.endSection;
      } else {
        groups.add(group);
        group = <CourseBlock>[course];
        groupEnd = course.endSection;
      }
    }
    if (group.isNotEmpty) groups.add(group);

    for (final cluster in groups) {
      final laneEnds = <int>[];
      final laneOf = <CourseBlock, int>{};
      for (final course in cluster) {
        var lane = laneEnds.indexWhere((end) => end < course.startSection);
        if (lane == -1) {
          lane = laneEnds.length;
          laneEnds.add(0);
        }
        laneEnds[lane] = course.endSection;
        laneOf[course] = lane;
      }
      final laneCount = laneEnds.isEmpty ? 1 : laneEnds.length;
      for (final course in cluster) {
        placed.add(_PlacedCourse(
          course: course,
          lane: laneOf[course] ?? 0,
          laneCount: laneCount,
        ));
      }
    }
  });
  return placed;
}

// ─────────────────────────── 页面 ───────────────────────────

/// 课表页（教务系统手机版风格）：左右翻周、点空白加课、点课程看详情。
///
/// 数据全部来自 [CourseRepository]；外层用 [ListenableBuilder] 监听仓库，
/// 增删改之后自动刷新，本页不再自己 addListener。
class TimetablePage extends StatefulWidget {
  const TimetablePage({super.key});

  @override
  State<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends State<TimetablePage> {
  late final PageController _pageController;

  /// 日视图的控制器：一周 7 页、整学期「周 × 7」页，左右滑动 = 翻一天。
  ///
  /// 只在进入日视图时创建（初始页按当前周/星期算好），避免首帧先显示第 1 天
  /// 再跳过去。离开日视图时可以复用，但为了初始页准确，每次进入都重建。
  PageController? _dayController;

  late int _week;

  /// 上次已知的「本周」周次，用来判断跨周（后台挂到下周再打开）。
  late int _todayWeek;

  /// 上次已知的「今天」是星期几（1 = 周一 … 7 = 周日）。
  /// 跨天时用来判断日视图是不是正停在「今天」这一列。
  late int _todayWeekday;

  /// 周视图 / 日视图切换开关。会话内记忆即可，不做持久化。
  bool _dayMode = false;

  /// 日视图当前选中的星期（1 = 周一 … 7 = 周日）。
  /// 只改这一列，不会带着周次一起翻。
  int _dayIndex = 1;

  @override
  void initState() {
    super.initState();
    _todayWeekday = DateTime.now().weekday;
    _todayWeek = ScheduleSettings.instance.currentWeek();
    _week = _todayWeek;
    _dayIndex = _todayWeekday;
    _pageController = PageController(initialPage: _week - 1);
    DayTicker.instance.addListener(_onDayChanged);
    // 学期设置改完（开学日期 / 总周数 / 人工偏移）要重算「本周」，
    // 并把浏览位置收回合法范围，否则总周数变小后 PageView 会停在不存在的一页。
    ScheduleSettings.instance.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    ScheduleSettings.instance.removeListener(_onSettingsChanged);
    DayTicker.instance.removeListener(_onDayChanged);
    _dayController?.dispose();
    _pageController.dispose();
    super.dispose();
  }

  /// 「第几周 + 星期几」→ 日视图 PageView 的页下标（每学期最多 30×7 页）。
  int _dayPageFor(int week, int day) => (week - 1) * 7 + (day - 1);

  /// 跨天 / 回前台：重绘「今天」高亮；如果跨周且用户原本停在当前周，
  /// 自动翻到新的本周，避免打开 App 还停在上周。
  ///
  /// 日视图额外处理：如果正停在「今天」这一列，就跟着换成新的今天；
  /// 用户故意停在别的星期时保持选择不动。
  void _onDayChanged() {
    if (!mounted) return;
    final todayWeekday = DateTime.now().weekday;
    final oldTodayWeekday = _todayWeekday;
    final week = ScheduleSettings.instance.currentWeek();
    // 是否原本停在「本周」：是的话跨周要跟着走到新的本周。
    final wasFollowingToday = _week == _todayWeek;
    setState(() {
      _todayWeekday = todayWeekday;
      _todayWeek = week;
      if (_dayMode && _dayIndex == oldTodayWeekday) {
        _dayIndex = todayWeekday;
      }
      // 周视图没有 PageView 时（未登录空态）保持原来的行为，不改 _week，
      // 等列表回来时和 PageView 的初始页仍然对得上。
      if (wasFollowingToday && (_dayMode || _pageController.hasClients)) {
        _week = week;
      }
    });
    // 日视图：跨天/跨周后把日视图控制器对齐到新的「今天」这一页。
    if (wasFollowingToday && _dayMode) {
      final controller = _dayController;
      if (controller != null && controller.hasClients) {
        controller.jumpToPage(_dayPageFor(_week, _dayIndex));
      }
      return;
    }
    if (wasFollowingToday && _pageController.hasClients) {
      _pageController.jumpToPage(week - 1);
    }
  }

  /// 设置变更：重算本周；原本停在「本周」的话跟着新的本周走，
  /// 原来浏览的周次超出新的总周数时收回到最后一页。
  void _onSettingsChanged() {
    if (!mounted) return;
    final settings = ScheduleSettings.instance;
    final todayWeek = settings.currentWeek();
    final wasFollowingToday = _week == _todayWeek;
    final target = (wasFollowingToday ? todayWeek : _week)
        .clamp(1, settings.semester.totalWeeks)
        .toInt();
    final needJump = target != _week;
    setState(() {
      _todayWeek = todayWeek;
      _week = target;
    });
    if (needJump) {
      // 总周数刚变过，PageView 的 itemCount 要下一帧才更新，等布局完再跳。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_pageController.hasClients &&
            _pageController.page?.round() != target - 1) {
          _pageController.jumpToPage(target - 1);
        }
        // 日视图的页数是「周数 × 7」，总周数变小后也要把日视图收回到合法页。
        final dayController = _dayController;
        final dayPage = _dayPageFor(target, _dayIndex);
        if (dayController != null &&
            dayController.hasClients &&
            dayController.page?.round() != dayPage) {
          dayController.jumpToPage(dayPage);
        }
      });
    }
  }

  // ── 翻周 ────────────────────────────────────────────────────

  void _goToWeek(int week) {
    final target = week
        .clamp(1, ScheduleSettings.instance.semester.totalWeeks)
        .toInt();
    if (target == _week) return;
    if (_dayMode) {
      // 日视图是「一天一页」：跳到目标周的同一天。
      final controller = _dayController;
      if (controller != null && controller.hasClients) {
        controller.animateToPage(
          _dayPageFor(target, _dayIndex),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
        return;
      }
    }
    _pageController.animateToPage(
      target - 1,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _jumpToToday() {
    final todayWeek = ScheduleSettings.instance.currentWeek();
    final todayWeekday = DateTime.now().weekday;
    if (_dayMode) {
      // 日视图：既回到本周，也把选中列换成今天。
      setState(() {
        _todayWeek = todayWeek;
        _todayWeekday = todayWeekday;
        _week = todayWeek;
        _dayIndex = todayWeekday;
      });
      final controller = _dayController;
      if (controller != null && controller.hasClients) {
        controller.jumpToPage(_dayPageFor(todayWeek, todayWeekday));
      }
      return;
    }
    _goToWeek(todayWeek);
  }

  /// 周视图 ⇄ 日视图。
  ///
  /// 日视图用**独立的 PageController、一天一页**（整学期 周×7 页）：
  /// 左右滑 = 翻一天（周日再滑就进入下周一），周视图仍然是翻一周。
  void _toggleDayMode() {
    if (!_dayMode) {
      // 进场默认：本周看今天，其它周看周一。
      final day = _week == ScheduleSettings.instance.currentWeek()
          ? DateTime.now().weekday
          : 1;
      _dayController?.dispose();
      // keepPage: false —— 不要从 PageStorage 恢复上次的页，
      // 否则重进日视图时可能恢复成别的天（例如上次停在周日）。
      _dayController = PageController(
        initialPage: _dayPageFor(_week, day),
        keepPage: false,
      );
      setState(() {
        _dayMode = true;
        _dayIndex = day;
        _todayWeekday = DateTime.now().weekday;
      });
      // 保险：首帧挂载后如果页和「周 + 星期」对不上，强制跳一次。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final controller = _dayController;
        if (controller == null || !controller.hasClients) return;
        final target = _dayPageFor(_week, _dayIndex);
        if (controller.page?.round() != target) {
          controller.jumpToPage(target);
        }
      });
      return;
    }
    setState(() => _dayMode = false);
    // 周视图的 PageView 重新挂载，把它对齐到当前浏览的周。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;
      if (_pageController.page?.round() == _week - 1) return;
      _pageController.jumpToPage(_week - 1);
    });
  }

  Future<void> _pickWeek() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _WeekPickerSheet(
        current: _week,
        today: ScheduleSettings.instance.currentWeek(),
      ),
    );
    if (picked == null || !mounted) return;
    _goToWeek(picked);
  }

  // ── 入口 ────────────────────────────────────────────────────

  void _openEmptyRooms() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const EmptyRoomPage()),
    );
  }

  /// 打开课程搜索页，回来后按结果定位到「那一周 / 那一天」。
  ///
  /// 周视图只要翻到目标周；日视图要先把选中列改成目标星期，再翻周 ——
  /// [_goToWeek] 在日视图里跳的是「目标周的同一天」，先改 [_dayIndex]
  /// 才能落在正确的那一页；等这一帧布局完再用 post-frame 兜底对齐一次
  /// （目标周正好是当前周时 [_goToWeek] 会直接返回，不发动画）。
  Future<void> _openSearch() async {
    final jump = await Navigator.of(context).push<SearchJump>(
      MaterialPageRoute(builder: (_) => const CourseSearchPage()),
    );
    if (jump == null || !mounted) return;
    if (_dayMode) {
      // 日视图：直接定位到那天那一页
      setState(() => _dayIndex = jump.day);
      _goToWeek(jump.week);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final controller = _dayController;
        if (controller == null || !controller.hasClients) return;
        controller.jumpToPage(_dayPageFor(jump.week, jump.day));
      });
    } else {
      _goToWeek(jump.week);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// 带「撤销」按钮的提示（删远端课只是隐藏，撤销就是 restoreHiddenCourse）
  void _snackWithUndo(String message, VoidCallback onUndo) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        action: SnackBarAction(label: '撤销', onPressed: onUndo),
      ));
  }

  Future<void> _openLogin() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
  }

  /// 顶部横幅的「多久没更新」文案：不足一天统一说「超过 12 小时」，
  /// 避免显示「已 0 天未更新」这种看不懂的说法。
  String _staleText(DateTime? cacheTime) {
    final time = cacheTime;
    if (time == null) return '课表还没有同步过';
    final days = DateTime.now().difference(time).inDays;
    return days >= 1 ? '课表已 $days 天未更新' : '课表已超过 12 小时未更新';
  }

  /// 顶部横幅的「同步」按钮：手动同步一次，成功 / 失败都只给一句人话。
  Future<void> _syncFromBanner() async {
    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      // 会话已经被确认失效清掉了：直接引导登录，别让用户看到「还没有登录」这种内部报错。
      await _openLogin();
      return;
    }
    try {
      final result = await repo.sync();
      if (!mounted) return;
      _snack('同步完成：${result.courseCount} 条课程安排');
    } on NtuAuthExpiredException {
      // 仓库已置 sessionExpired，横幅下一帧会切成「重新登录」。
      if (!mounted) return;
      _snack('登录已过期，请重新登录');
    } catch (error) {
      if (!mounted) return;
      _snack('同步失败：${_friendlySyncError(error)}');
    }
  }

  /// 把同步异常转成用户看得懂的一句话：不再直接暴露异常类型名和 JS 错误码。
  String _friendlySyncError(Object error) {
    if (error is NtuApiException) {
      return error.message.replaceFirst('JSERR:', '');
    }
    return '网络状态不佳，请稍后重试';
  }

  // ── 添加 / 编辑课程 ──────────────────────────────────────────

  void _handleEmptyTap(int day, int section) {
    final endSection = section < kSectionCount ? section + 1 : kSectionCount;
    _openEditor(day: day, startSection: section, endSection: endSection, week: _week);
  }

  Future<void> _openEditor({
    CourseBlock? initial,
    required int day,
    required int startSection,
    required int endSection,
    int? week,
  }) async {
    final result = await showModalBottomSheet<CourseBlock>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _CourseEditorSheet(
          initial: initial,
          day: day,
          startSection: startSection,
          endSection: endSection,
          week: week ?? _week,
        ),
      ),
    );
    if (result == null || !mounted) return;
    final repo = CourseRepository.instance;
    if (initial == null) {
      await repo.addCustomCourse(result);
      if (!mounted) return;
      _snack('已添加 · 记得重新写入系统日历');
    } else {
      await repo.updateCustomCourse(result);
      if (!mounted) return;
      _snack('已更新 · 记得重新写入系统日历');
    }
  }

  // ── 课程详情 ────────────────────────────────────────────────

  Future<void> _showCourseDetail(CourseBlock course) async {
    final isCustom = CourseRepository.instance.isCustomCourse(course);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) {
        final ink = _inkColor(ctx);
        final sub = _subColor(ctx);
        return SingleChildScrollView(
          // 课程详情弹层的「关闭/删除」按钮别被系统导航条挡住
          padding: EdgeInsets.fromLTRB(
              18, 0, 18, 16 + MediaQuery.viewPaddingOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                course.name,
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: ink),
              ),
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: _isDark(ctx) ? AppColors.darkCard : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(children: [
                  _DetailRow(
                    label: '时间',
                    value: '周${kWeekdayNames[course.day - 1]} '
                        '${course.sectionLabel} · '
                        '${ScheduleSettings.instance.sectionTimes[course.startSection - 1].start}–'
                        '${ScheduleSettings.instance.sectionTimes[course.endSection - 1].end}',
                  ),
                  _DetailRow(label: '地点', value: _placeText(course)),
                  _DetailRow(
                      label: '教师',
                      value:
                          course.teacher.isEmpty ? '未填写' : course.teacher),
                  _DetailRow(label: '周次', value: _weekLabel(course)),
                ]),
              ),
              const SizedBox(height: 14),
              if (isCustom) ...[
                SizedBox(
                  height: 46,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _openEditor(
                        initial: course,
                        day: course.day,
                        startSection: course.startSection,
                        endSection: course.endSection,
                      );
                    },
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: const Text('编辑'),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              // 本周调课：只影响当前浏览的这一周，教务系统里的时间不变
              SizedBox(
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _openMoveSheet(course);
                  },
                  icon: const Icon(Icons.swap_horiz, size: 17),
                  label: const Text('本周调课'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 46,
                child: TextButton.icon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _deleteCourse(course);
                  },
                  style: TextButton.styleFrom(foregroundColor: AppColors.red),
                  icon: const Icon(Icons.delete_outline, size: 17),
                  label: const Text('删除这节课'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 46,
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('关闭'),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isCustom ? '手工添加的课程，可随时编辑或删除' : '教务系统同步的课程，删除后只从当前课表隐藏',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10.5, color: sub),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 删除这节课（手工课直接删，同步课只隐藏）后给提示
  Future<void> _deleteCourse(CourseBlock course) async {
    final repo = CourseRepository.instance;
    final wasCustom = repo.isCustomCourse(course);
    await repo.deleteCourse(course);
    if (!mounted) return;
    if (wasCustom) {
      _snack('已删除');
    } else {
      // 远端课只是记进 hiddenIds，给一个撤销入口，否则误删后只能清 App 数据。
      _snackWithUndo(
        '已从当前课表移除',
        () => repo.restoreHiddenCourse(course.id),
      );
    }
  }

  // ── 本周调课 ────────────────────────────────────────────────

  /// 打开「本周调课」弹层：把 [course] 在 [_week] 这一周挪到别的星期 / 节次。
  ///
  /// 弹层只收集「周次 / 星期几 / 第几节」，真正的数据改动交给
  /// [CourseRepository.moveCourseThisWeek]：同步课保留教务数据、只在本周隐藏 +
  /// 建副本，手工课直接改自身。成功后给一个「撤销」入口。
  Future<void> _openMoveSheet(CourseBlock course) async {
    final draft = await showModalBottomSheet<_MoveWeekDraft>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _MoveWeekSheet(
        course: course,
        initialWeek: _week,
        initialDay: course.day,
        initialStart: course.startSection,
        initialEnd: course.endSection,
      ),
    );
    if (draft == null || !mounted) return;
    final repo = CourseRepository.instance;
    try {
      final result = await repo.moveCourseThisWeek(
        course,
        week: draft.week,
        day: draft.day,
        startSection: draft.startSection,
        endSection: draft.endSection,
      );
      if (!mounted) return;
      _snackWithUndo(
        '已调课 · 记得重新写入系统日历',
        () => repo.undoMoveWeek(result),
      );
    } catch (e) {
      if (!mounted) return;
      _snack('调课失败：$e');
    }
  }

  // ── 构建 ────────────────────────────────────────────────────

  /// 当前页是不是「今天」：
  /// - 周视图：停在当前周就是；
  /// - 日视图：还要求选中列就是今天（本周内翻到别的星期时应变灰）。
  bool get _isOnToday {
    if (_week != ScheduleSettings.instance.currentWeek()) return false;
    if (!_dayMode) return true;
    return _dayIndex == DateTime.now().weekday;
  }

  /// 日视图的一周一页。
  ///
  /// 一天一页（整学期 `totalWeeks × 7` 页）：左右滑动 = 翻一天，
  /// 滑到周日再往后就是下周一（[_week] 由 onPageChanged 跟着更新）。
  Widget _buildDayPages(List<CourseBlock> courses) {
    final totalWeeks = ScheduleSettings.instance.semester.totalWeeks;
    final controller = _dayController ??=
        PageController(initialPage: _dayPageFor(_week, _dayIndex));
    return PageView.builder(
      controller: controller,
      itemCount: totalWeeks * 7,
      onPageChanged: (index) {
        final week = index ~/ 7 + 1;
        final day = index % 7 + 1;
        if (week == _week && day == _dayIndex) return;
        setState(() {
          _week = week;
          _dayIndex = day;
        });
      },
      itemBuilder: (context, index) {
        final week = index ~/ 7 + 1;
        final day = index % 7 + 1;
        final dayCourses = courses
            .where((course) => course.day == day && course.activeIn(week))
            .toList()
          ..sort((a, b) => a.startSection.compareTo(b.startSection));
        return _DayView(
          week: week,
          dayIndex: day,
          courses: dayCourses,
          onSelectDay: (target) {
            setState(() => _dayIndex = target);
            controller.animateToPage(
              _dayPageFor(_week, target),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            );
          },
          onTapCourse: _showCourseDetail,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = CourseRepository.instance;
    // 教务系统手机版是白底课表；深色模式沿用 App 的深底
    return ColoredBox(
      color: _isDark(context) ? AppColors.darkBg : Colors.white,
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: repo,
          builder: (context, _) {
            final courses = repo.courses;
            final showLoginPrompt = courses.isEmpty && !repo.isBound;
            return Column(children: [
              _TimetableHeader(
                week: _week,
                dayMode: _dayMode,
                isOnToday: _isOnToday,
                onPickWeek: _pickWeek,
                onToday: _jumpToToday,
                onWeekView: _toggleDayMode,
                onAdd: () => _openEditor(
                  // 日视图下「＋」默认加到当前查看的那天，周视图保持原来的今天
                  day: _dayMode ? _dayIndex : DateTime.now().weekday,
                  startSection: 1,
                  endSection: 2,
                ),
                onEmptyRooms: _openEmptyRooms,
                onSearch: _openSearch,
              ),
              // 细横幅：登录过期优先于「缓存过期」，两者都不需要时完全不占高度。
              if (repo.sessionExpired)
                _SyncStatusBanner(
                  text: '登录已过期，课表可能不是最新',
                  actionLabel: '重新登录',
                  onAction: () {
                    _openLogin();
                  },
                )
              else if (repo.cacheStale && repo.hasCachedTimetable)
                _SyncStatusBanner(
                  text: _staleText(repo.cacheTime),
                  actionLabel: '同步',
                  onAction: () {
                    _syncFromBanner();
                  },
                ),
              if (_dayMode)
                Expanded(
                  child: showLoginPrompt
                      ? _LoginPrompt(onLogin: _openLogin)
                      : _buildDayPages(courses),
                )
              else ...[
                _WeekdayHeader(week: _week),
                Expanded(
                  child: showLoginPrompt
                      ? _LoginPrompt(onLogin: _openLogin)
                      : PageView.builder(
                          controller: _pageController,
                          itemCount:
                              ScheduleSettings.instance.semester.totalWeeks,
                          onPageChanged: (index) {
                            final week = index + 1;
                            if (week == _week) return;
                            setState(() => _week = week);
                          },
                          itemBuilder: (context, index) => _GridPage(
                            week: index + 1,
                            courses: courses,
                            onTapCourse: _showCourseDetail,
                            onLongPressCourse: _openMoveSheet,
                            onTapEmpty: _handleEmptyTap,
                          ),
                        ),
                ),
              ],
            ]);
          },
        ),
      ),
    );
  }
}

// ─────────────────────────── 顶部区域 ───────────────────────────

class _TimetableHeader extends StatelessWidget {
  const _TimetableHeader({
    required this.week,
    required this.dayMode,
    required this.isOnToday,
    required this.onPickWeek,
    required this.onToday,
    required this.onWeekView,
    required this.onAdd,
    required this.onEmptyRooms,
    required this.onSearch,
  });

  final int week;

  /// 当前是否处于日视图（决定右上角切换按钮的图标和提示语）
  final bool dayMode;

  /// 当前页是不是「今天」：周视图 = 本周；日视图 = 本周且当天。
  /// 「今天」按钮只有在这里为 true 时才高亮，否则是灰色可点。
  final bool isOnToday;
  final VoidCallback onPickWeek;
  final VoidCallback onToday;
  final VoidCallback onWeekView;
  final VoidCallback onAdd;
  final VoidCallback onEmptyRooms;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    final dark = _isDark(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          // 明确的「今天」文字按钮：滑到别的周/别的天之后一眼能找到回今天的入口
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onToday,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: isOnToday
                    ? AppColors.blue
                    : (dark ? AppColors.darkCard : const Color(0xFFF1F2F4)),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '今天',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: isOnToday ? Colors.white : ink,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // 搜索入口：紧挨「今天」右侧，点开课程搜索页
          Tooltip(
            message: '搜索课程',
            child: _ToolIconButton(icon: Icons.search, onTap: onSearch),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPickWeek,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(
                '第 $week 周',
                style: TextStyle(
                    fontSize: 18,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: ink),
              ),
              Icon(Icons.arrow_drop_down, size: 20, color: sub),
            ]),
          ),
          const Spacer(),
          Tooltip(
            message: dayMode ? '切换到周视图' : '切换到日视图',
            child: _ToolIconButton(
              icon: dayMode
                  ? Icons.view_agenda_outlined
                  : Icons.view_week_outlined,
              onTap: onWeekView,
            ),
          ),
          const SizedBox(width: 4),
          _AddCircleButton(onTap: onAdd),
        ]),
        Padding(
          padding: const EdgeInsets.only(left: 34, top: 2),
          child: Row(children: [
            Expanded(
              child: Text(
                ScheduleSettings.instance.semester.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: sub),
              ),
            ),
            const SizedBox(width: 8),
            _EmptyRoomChip(onTap: onEmptyRooms),
          ]),
        ),
      ]),
    );
  }
}

class _ToolIconButton extends StatelessWidget {
  const _ToolIconButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 34,
      height: 34,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Icon(icon, size: 20, color: _inkColor(context)),
        ),
      ),
    );
  }
}

/// 黑底白加号的「添加」按钮
class _AddCircleButton extends StatelessWidget {
  const _AddCircleButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _addButtonBg(context),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(Icons.add, size: 21, color: _addButtonFg(context)),
        ),
      ),
    );
  }
}

class _EmptyRoomChip extends StatelessWidget {
  const _EmptyRoomChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = _isDark(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: dark ? AppColors.darkCard : Colors.white,
          borderRadius: BorderRadius.circular(99),
          border:
              Border.all(color: dark ? AppColors.darkLine : _kLightDivider),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.meeting_room_outlined,
              size: 13, color: _subColor(context)),
          const SizedBox(width: 4),
          Text('空教室',
              style: TextStyle(fontSize: 11, color: _inkColor(context))),
        ]),
      ),
    );
  }
}

// ─────────────────────────── 过期/同步提示横幅 ───────────────────────────

/// 课表顶部的细提示条：登录过期 / 缓存过期时出现，右侧带一个动作按钮。
///
/// 不用 [MaterialBanner]：它自带图标、内边距和下划线，占的高度也偏高；
/// 这里只要一条 36 高、不抢眼但一眼能看见的提示。
class _SyncStatusBanner extends StatelessWidget {
  const _SyncStatusBanner({
    required this.text,
    required this.actionLabel,
    required this.onAction,
  });

  final String text;

  /// 右侧按钮文案：「重新登录」或「同步」
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final dark = _isDark(context);
    // 浅色用浅黄底 + 深棕字，深色用卡片底 + 暖黄字，和登录页顶部提示一致。
    final fg = dark ? const Color(0xFFE8C766) : const Color(0xFF8A5A00);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Container(
        height: 36,
        padding: const EdgeInsets.only(left: 11, right: 2),
        decoration: BoxDecoration(
          color: dark ? AppColors.darkCard : const Color(0xFFFFF6E0),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: [
          Icon(Icons.info_outline, size: 14, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: fg),
            ),
          ),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: fg,
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(actionLabel),
          ),
        ]),
      ),
    );
  }
}

// ─────────────────────────── 星期表头 ───────────────────────────

class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader({required this.week});

  final int week;

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    final dark = _isDark(context);
    final today = DateTime.now();
    final monday = ScheduleSettings.instance.semester.weekStart(week);

    return Container(
      height: _kHeaderHeight,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: dark ? AppColors.darkLine : _kLightLine),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 最左侧显示这一周的月份
          SizedBox(
            width: _kTimeColumnWidth,
            child: Center(
              child: Text('${monday.month}月',
                  style: TextStyle(fontSize: 12, color: sub)),
            ),
          ),
          for (var day = 1; day <= _kDayCount; day++)
            Expanded(
              child: _dayCell(
                  day: day, today: today, ink: ink, sub: sub, dark: dark),
            ),
        ],
      ),
    );
  }

  Widget _dayCell({
    required int day,
    required DateTime today,
    required Color ink,
    required Color sub,
    required bool dark,
  }) {
    final date = ScheduleSettings.instance.semester.dateOf(week, day);
    final isToday = date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;
    // 「换月」那天：1 号且不是周一（周一时月份已经在左侧列显示了）
    final isMonthStart = date.day == 1 && day != 1;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          kWeekdayNames[day - 1],
          style: TextStyle(
            fontSize: 13,
            height: 1.1,
            fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
            color: isToday ? AppColors.blue : sub,
          ),
        ),
        const SizedBox(height: 2),
        if (isMonthStart)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
            decoration: BoxDecoration(
              color: dark ? const Color(0xFFE9ECF2) : const Color(0xFF17191E),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '${date.month}月',
              style: TextStyle(
                fontSize: 10,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: dark ? const Color(0xFF0F1115) : Colors.white,
              ),
            ),
          )
        else
          Text(
            '${date.day}',
            style: TextStyle(
              fontSize: 15,
              height: 1.1,
              fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
              color: isToday ? AppColors.blue : ink,
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────── 日视图 ───────────────────────────

/// 日视图：顶部星期 chips + 当天课程卡片列表。
///
/// 日期口径与 [_WeekdayHeader] 一致，统一走
/// `ScheduleSettings.instance.semester.dateOf(week, day)`。
class _DayView extends StatelessWidget {
  const _DayView({
    required this.week,
    required this.dayIndex,
    required this.courses,
    required this.onSelectDay,
    required this.onTapCourse,
  });

  final int week;
  final int dayIndex;

  /// 已按「周次 + 星期」过滤、并按开始节次排好序的课程。
  final List<CourseBlock> courses;
  final ValueChanged<int> onSelectDay;
  final ValueChanged<CourseBlock> onTapCourse;

  @override
  Widget build(BuildContext context) {
    final sub = _subColor(context);
    final date = ScheduleSettings.instance.semester.dateOf(week, dayIndex);
    final today = DateTime.now();
    final isToday = date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
        child: Row(children: [
          Expanded(
            child: Row(children: [
              for (var day = 1; day <= _kDayCount; day++)
                Expanded(
                  child: _DayChip(
                    label: kWeekdayNames[day - 1],
                    selected: day == dayIndex,
                    onTap: () => onSelectDay(day),
                  ),
                ),
            ]),
          ),
          const SizedBox(width: 10),
          Text(
            '${date.month}月${date.day}日',
            style: TextStyle(
              fontSize: 12,
              fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
              color: isToday ? AppColors.blue : sub,
            ),
          ),
        ]),
      ),
      Expanded(
        child: courses.isEmpty
            ? const _DayEmptyState()
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
                  for (final course in courses)
                    _DayCourseCard(
                      course: course,
                      onTap: () => onTapCourse(course),
                    ),
                ],
              ),
      ),
    ]);
  }
}

/// 日视图顶部的星期 chip：选中蓝底白字，未选中浅灰底。
class _DayChip extends StatelessWidget {
  const _DayChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  /// [kWeekdayNames] 里的单字（「一」…「日」），显示时补「周」
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = _isDark(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? AppColors.blue
                : (dark ? AppColors.darkCard : const Color(0xFFF1F2F4)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '周$label',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : _inkColor(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 日视图里的一节课：左侧节次 + 起止时间（课程 accent 色），
/// 右侧课程名、校区/教室、教师。点卡片走 [_TimetablePageState._showCourseDetail]。
class _DayCourseCard extends StatelessWidget {
  const _DayCourseCard({required this.course, required this.onTap});

  final CourseBlock course;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    final dark = _isDark(context);
    final accent = _kCourseAccents[course.colorSlot % _kCourseAccents.length];
    final times = ScheduleSettings.instance.sectionTimes;
    // 节次下标防御一下：即使设置里作息条数异常也别越界
    final startIndex =
        (course.startSection - 1).clamp(0, kSectionCount - 1).toInt();
    final endIndex =
        (course.endSection - 1).clamp(0, kSectionCount - 1).toInt();
    final startTime =
        startIndex < times.length ? times[startIndex].start : '--:--';
    final endTime = endIndex < times.length ? times[endIndex].end : '--:--';
    final campusLabel =
        course.campus.isEmpty ? '@未知校区' : '@${course.campus}校区';
    final place =
        course.room.isEmpty ? campusLabel : '$campusLabel ${course.room}';
    final teacherText = course.teacher.isEmpty ? '教师未填写' : course.teacher;

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 56,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 最长会出现「第 10-12 节」，窄屏下等比缩一点，避免换行
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    course.sectionLabel,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  startTime,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.25,
                    color: accent.withValues(alpha: 0.85),
                  ),
                ),
                Text(
                  endTime,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.25,
                    color: accent.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 1,
            height: 42,
            color: dark ? _kDarkLine : _kLightDivider,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 5),
                Row(children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      place,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, height: 1.2, color: sub),
                    ),
                  ),
                ]),
                const SizedBox(height: 3),
                Text(
                  teacherText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, height: 1.2, color: sub),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 该天没课时的空态（重复一句指引：日视图本身不支持点空白加课）
class _DayEmptyState extends StatelessWidget {
  const _DayEmptyState();

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_available_outlined, size: 40, color: sub),
            const SizedBox(height: 12),
            Text(
              '这一天没有课',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '可以在周视图里点空白格子加课',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.6, color: sub),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────── 网格页（一周一页） ───────────────────────────

class _GridPage extends StatelessWidget {
  const _GridPage({
    required this.week,
    required this.courses,
    required this.onTapCourse,
    required this.onLongPressCourse,
    required this.onTapEmpty,
  });

  final int week;
  final List<CourseBlock> courses;
  final ValueChanged<CourseBlock> onTapCourse;

  /// 长按课程块：打开「本周调课」弹层
  final ValueChanged<CourseBlock> onLongPressCourse;
  final void Function(int day, int section) onTapEmpty;

  @override
  Widget build(BuildContext context) {
    final line = _lineColor(context);
    // 只渲染「本周要上」的课。
    // 之前把「非本周」的课也画成灰块，会和本周同一格的课重叠、文字糊在一起，
    // 所以现在直接不显示（周次信息在课程详情里能看到）。
    final active = courses.where((course) => course.activeIn(week)).toList();
    final activePlaced = _layoutCourses(active);

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 12),
      child: SizedBox(
        height: _kRowHeight * kSectionCount,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 不能是 const：作息改了以后要跟着重建，const 实例会被框架跳过更新。
            _SectionTimeColumn(),
            Expanded(
              child: LayoutBuilder(builder: (context, constraints) {
                final columnWidth = constraints.maxWidth / _kDayCount;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final local = details.localPosition;
                    // 点空白格子：坐标 → 星期 / 节次
                    final day =
                        (local.dx / columnWidth).floor().clamp(0, _kDayCount - 1).toInt() +
                            1;
                    final section =
                        (local.dy / _kRowHeight).floor().clamp(0, kSectionCount - 1).toInt() +
                            1;
                    onTapEmpty(day, section);
                  },
                  child: Stack(children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _GridPainter(
                          rowHeight: _kRowHeight,
                          sectionCount: kSectionCount,
                          dayCount: _kDayCount,
                          columnWidth: columnWidth,
                          lineColor: line,
                          verticalLineColor: line.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    for (final placed in activePlaced)
                      _buildBlock(placed, columnWidth, inactive: false),
                  ]),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlock(
    _PlacedCourse placed,
    double columnWidth, {
    required bool inactive,
  }) {
    final laneWidth = columnWidth / placed.laneCount;
    var blockWidth = laneWidth - 4;
    if (blockWidth < 8) blockWidth = 8;
    final sections =
        placed.course.endSection - placed.course.startSection + 1;
    var blockHeight = sections * _kRowHeight - 4;
    if (blockHeight < 20) blockHeight = 20;
    return Positioned(
      left: (placed.course.day - 1) * columnWidth + placed.lane * laneWidth + 2,
      top: (placed.course.startSection - 1) * _kRowHeight + 2,
      width: blockWidth,
      height: blockHeight,
      child: _CourseBlockView(
        course: placed.course,
        inactive: inactive,
        onTap: () => onTapCourse(placed.course),
        onLongPress: () => onLongPressCourse(placed.course),
      ),
    );
  }
}

class _SectionTimeColumn extends StatelessWidget {
  const _SectionTimeColumn();

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    final times = ScheduleSettings.instance.sectionTimes;
    return SizedBox(
      width: _kTimeColumnWidth,
      child: Column(children: [
        for (var i = 0; i < kSectionCount; i++)
          SizedBox(
            height: _kRowHeight,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${i + 1}',
                  style: TextStyle(
                      fontSize: 14,
                      height: 1.1,
                      fontWeight: FontWeight.w500,
                      color: ink),
                ),
                const SizedBox(height: 2),
                Text(
                    i < times.length ? times[i].start : '--:--',
                    style: TextStyle(fontSize: 9, height: 1.15, color: sub)),
                Text(
                    i < times.length ? times[i].end : '',
                    style: TextStyle(fontSize: 9, height: 1.15, color: sub)),
              ],
            ),
          ),
      ]),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.rowHeight,
    required this.sectionCount,
    required this.dayCount,
    required this.columnWidth,
    required this.lineColor,
    required this.verticalLineColor,
  });

  final double rowHeight;
  final int sectionCount;
  final int dayCount;
  final double columnWidth;
  final Color lineColor;
  final Color verticalLineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final horizontal = Paint()
      ..color = lineColor
      ..strokeWidth = 1;
    for (var i = 1; i <= sectionCount; i++) {
      final y = rowHeight * i - 0.5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), horizontal);
    }
    final vertical = Paint()
      ..color = verticalLineColor
      ..strokeWidth = 1;
    for (var i = 1; i < dayCount; i++) {
      final x = columnWidth * i - 0.5;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), vertical);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.rowHeight != rowHeight ||
      oldDelegate.sectionCount != sectionCount ||
      oldDelegate.dayCount != dayCount ||
      oldDelegate.columnWidth != columnWidth ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.verticalLineColor != verticalLineColor;
}

// ─────────────────────────── 课程块 ───────────────────────────

class _CourseBlockView extends StatelessWidget {
  const _CourseBlockView({
    required this.course,
    required this.inactive,
    required this.onTap,
    required this.onLongPress,
  });

  final CourseBlock course;

  /// 「非本周」灰块：灰色配色 + 内容半透明 + 顶部「非本周」小字
  final bool inactive;
  final VoidCallback onTap;

  /// 长按：打开「本周调课」（只影响这周）
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final dark = _isDark(context);
    final accent = inactive
        ? (dark ? _kInactiveInkDark : _kInactiveInkLight)
        : _kCourseAccents[course.colorSlot % _kCourseAccents.length];
    final fill = inactive
        ? (dark ? _kInactiveFillDark : _kInactiveFillLight)
        : accent.withValues(alpha: dark ? _kFillAlphaDark : _kFillAlphaLight);
    final bar =
        inactive ? (dark ? _kInactiveBarDark : _kInactiveBarLight) : accent;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // 灰块也能点：弹同一条详情（避免点灰块被当成「点空白 → 添加课程」）
      onTap: onTap,
      // 长按：本周调课（比进详情再点按钮快）
      onLongPress: onLongPress,
      child: LayoutBuilder(builder: (context, constraints) {
        final blockWidth = constraints.maxWidth;
        final contentHeight = constraints.maxHeight - _kBlockBarHeight - 8;
        final padH = blockWidth < 44 ? 2.0 : 5.0;
        return ClipRRect(
          borderRadius: BorderRadius.circular(_kBlockRadius),
          child: ColoredBox(
            color: fill,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: _kBlockBarHeight,
                  child: ColoredBox(color: bar),
                ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(padH, 4, padH, 4),
                    child: _content(
                      contentWidth: blockWidth - padH * 2,
                      contentHeight: contentHeight,
                      accent: accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  /// 按块的实际宽高分配行数，保证小格子（单节 / 分道）也不会溢出。
  Widget _content({
    required double contentWidth,
    required double contentHeight,
    required Color accent,
  }) {
    const nameLine = 14.0;
    const campusBlock = 13.0;
    const roomLine = 12.5;
    const labelBlock = 11.5;

    final available = contentHeight - (inactive ? labelBlock : 0.0);
    final showCampus =
        contentWidth >= 30 && available >= nameLine + campusBlock;
    var nameLines =
        ((available - (showCampus ? campusBlock : 0.0)) / nameLine).floor();
    nameLines = nameLines.clamp(1, 4).toInt();
    final used = nameLines * nameLine + (showCampus ? campusBlock : 0.0);
    final roomLines = course.room.isEmpty
        ? 0
        : ((available - used) / roomLine).floor().clamp(0, 2).toInt();
    final campusLabel =
        course.campus.isEmpty ? '@未知校区' : '@${course.campus}校区';

    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          course.name,
          maxLines: nameLines,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: accent),
        ),
        if (showCampus) ...[
          const SizedBox(height: 1),
          Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                  color: accent, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                campusLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, height: 1.15, color: accent),
              ),
            ),
          ]),
        ],
        if (roomLines > 0) ...[
          const SizedBox(height: 1),
          Text(
            course.room,
            maxLines: roomLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              height: 1.2,
              color: accent.withValues(alpha: 0.85),
            ),
          ),
        ],
      ],
    );

    final faded = inactive ? Opacity(opacity: 0.6, child: texts) : texts;
    if (!inactive) return faded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '非本周',
          style: TextStyle(
              fontSize: 9,
              height: 1.1,
              fontWeight: FontWeight.w600,
              color: accent),
        ),
        const SizedBox(height: 1),
        faded,
      ],
    );
  }
}

// ─────────────────────────── 选择周次弹层 ───────────────────────────

class _WeekPickerSheet extends StatelessWidget {
  const _WeekPickerSheet({required this.current, required this.today});

  final int current;

  /// 当前真实周次（「回到今天」的目标）
  final int today;

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    final dark = _isDark(context);
    // 底部弹层不会被系统导航条/手势条自动让位（showModalBottomSheet 的
    // useSafeArea 只管上左右），这里手动加上底部安全区，避免最后一行周次被挡住。
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final totalWeeks = ScheduleSettings.instance.semester.totalWeeks;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Text('选择周次',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700, color: ink)),
            const Spacer(),
            Text('共 $totalWeeks 周',
                style: TextStyle(fontSize: 11, color: sub)),
          ]),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalWeeks,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.1,
            ),
            itemBuilder: (context, index) {
              final week = index + 1;
              final selected = week == current;
              return GestureDetector(
                onTap: () => Navigator.of(context).pop(week),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? AppColors.blue
                        : (dark
                            ? AppColors.darkCard
                            : const Color(0xFFF3F4F6)),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    '第 $week 周',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? Colors.white : ink,
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(today),
              child: Text(
                current == today ? '本周 · 第 $today 周' : '回到今天 · 第 $today 周',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────── 添加 / 编辑课程弹层 ───────────────────────────

class _CourseEditorSheet extends StatefulWidget {
  const _CourseEditorSheet({
    this.initial,
    required this.day,
    required this.startSection,
    required this.endSection,
    this.week = 1,
  });

  final CourseBlock? initial;
  final int day;
  final int startSection;
  final int endSection;

  /// 当前浏览的周次：新增课程时默认「只排这一周」（补课/调课最常见的场景）
  final int week;

  @override
  State<_CourseEditorSheet> createState() => _CourseEditorSheetState();
}

class _CourseEditorSheetState extends State<_CourseEditorSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _teacherController;
  late final TextEditingController _roomController;

  late int _day;
  late int _startSection;
  late int _endSection;
  late int _startWeek;
  late int _endWeek;
  late WeekParity _parity;
  late String _campus;

  /// 表单校验提示。弹层开着的时候 SnackBar 会被弹层本身盖住（在弹层所在
  /// route 之下的 Scaffold 里），所以错误信息直接内联在表单里显示。
  String? _error;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _nameController = TextEditingController(text: initial?.name ?? '');
    _teacherController = TextEditingController(text: initial?.teacher ?? '');
    _roomController = TextEditingController(text: initial?.room ?? '');
    _day = initial?.day ?? widget.day;
    _startSection = initial?.startSection ?? widget.startSection;
    _endSection = initial?.endSection ?? widget.endSection;
    _campus = initial != null && _kCampuses.contains(initial.campus)
        ? initial.campus
        : _kCampuses.first;
    final range = _weekRangeOf(initial);
    _startWeek = range.start;
    _endWeek = range.end;
    _parity = range.parity;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _teacherController.dispose();
    _roomController.dispose();
    super.dispose();
  }

  /// 从已有课程反推「起止周 + 单双周」，用于编辑时预填。
  ({int start, int end, WeekParity parity}) _weekRangeOf(CourseBlock? course) {
    final totalWeeks = ScheduleSettings.instance.semester.totalWeeks;
    if (course == null) {
      // 新增：默认只排当前浏览的这一周，用户可以手动改成整学期。
      final week = widget.week.clamp(1, totalWeeks).toInt();
      return (start: week, end: week, parity: WeekParity.every);
    }
    final mask = course.weekMask;
    if (mask == null) {
      return (start: 1, end: totalWeeks, parity: course.parity);
    }
    final weeks = <int>[];
    for (var week = 1; week <= totalWeeks; week++) {
      if ((mask & (1 << (week - 1))) != 0) weeks.add(week);
    }
    if (weeks.isEmpty) {
      return (start: 1, end: totalWeeks, parity: WeekParity.every);
    }
    var parity = WeekParity.every;
    if (weeks.length > 1) {
      if (weeks.every((week) => week.isOdd)) parity = WeekParity.odd;
      if (weeks.every((week) => week.isEven)) parity = WeekParity.even;
    }
    return (start: weeks.first, end: weeks.last, parity: parity);
  }

  int _buildWeekMask() {
    var mask = 0;
    for (var week = _startWeek; week <= _endWeek; week++) {
      if (_parity == WeekParity.odd && week.isEven) continue;
      if (_parity == WeekParity.even && week.isOdd) continue;
      mask |= 1 << (week - 1);
    }
    return mask;
  }

  void _save() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请先填写课程名');
      return;
    }
    final weekMask = _buildWeekMask();
    // 单/双周过滤后可能一周都不剩（例如「第 2 周」+ 单周），
    // 这时 activeIn 永远为 false，课会存成一条永远不显示的记录。
    if (weekMask == 0) {
      setState(() => _error = '所选周次里没有符合条件的周，请调整起止周或单双周');
      return;
    }
    Navigator.of(context).pop(CourseBlock(
      id: widget.initial?.id ?? '',
      name: name,
      teacher: _teacherController.text.trim(),
      room: _roomController.text.trim(),
      campus: _campus,
      day: _day,
      startSection: _startSection,
      endSection: _endSection,
      weekMask: weekMask,
      colorIndex: _stableColorIndex(name),
    ));
  }

  InputDecoration _inputDecoration(String hint) {
    final dark = _isDark(context);
    final sub = _subColor(context);
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: dark ? AppColors.darkCard : Colors.white,
      hintText: hint,
      hintStyle: TextStyle(fontSize: 13, color: sub),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppColors.blue),
      ),
    );
  }

  Widget _parityChip(WeekParity parity, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _parity == parity,
      showCheckmark: false,
      onSelected: (_) => setState(() => _parity = parity),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isEditing ? '编辑课程' : '添加课程',
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w700, color: ink),
            ),
            const SizedBox(height: 3),
            Text(
              '周${kWeekdayNames[_day - 1]} · 第 $_startSection-$_endSection 节',
              style: TextStyle(fontSize: 11.5, color: sub),
            ),
            const SizedBox(height: 14),
            const _SheetFieldLabel('课程名'),
            TextField(
              controller: _nameController,
              textInputAction: TextInputAction.next,
              decoration: _inputDecoration('例如：大学物理（一）'),
            ),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _SheetFieldLabel('教师'),
                    TextField(
                      controller: _teacherController,
                      textInputAction: TextInputAction.next,
                      decoration: _inputDecoration('选填'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _SheetFieldLabel('教室'),
                    TextField(
                      controller: _roomController,
                      textInputAction: TextInputAction.done,
                      decoration: _inputDecoration('选填'),
                    ),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            const _SheetFieldLabel('星期'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (var day = 1; day <= _kDayCount; day++)
                ChoiceChip(
                  label: Text(kWeekdayNames[day - 1]),
                  selected: _day == day,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _day = day),
                ),
            ]),
            const SizedBox(height: 14),
            const _SheetFieldLabel('校区'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final campus in _kCampuses)
                ChoiceChip(
                  label: Text(campus),
                  selected: _campus == campus,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _campus = campus),
                ),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: _Stepper(
                  label: '开始节',
                  value: _startSection,
                  min: 1,
                  max: kSectionCount,
                  onChanged: (value) => setState(() {
                    _startSection = value;
                    if (_endSection < value) _endSection = value;
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Stepper(
                  label: '结束节',
                  value: _endSection,
                  min: 1,
                  max: kSectionCount,
                  onChanged: (value) => setState(() {
                    _endSection = value;
                    if (_startSection > value) _startSection = value;
                  }),
                ),
              ),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: _Stepper(
                  label: '开始周',
                  value: _startWeek,
                  min: 1,
                  max: ScheduleSettings.instance.semester.totalWeeks,
                  suffix: '周',
                  onChanged: (value) => setState(() {
                    _startWeek = value;
                    if (_endWeek < value) _endWeek = value;
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Stepper(
                  label: '结束周',
                  value: _endWeek,
                  min: 1,
                  max: ScheduleSettings.instance.semester.totalWeeks,
                  suffix: '周',
                  onChanged: (value) => setState(() {
                    _endWeek = value;
                    if (_startWeek > value) _startWeek = value;
                  }),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 6, children: [
              _parityChip(WeekParity.every, '每周'),
              _parityChip(WeekParity.odd, '单周'),
              _parityChip(WeekParity.even, '双周'),
            ]),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _error!,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.red),
                ),
              ),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46)),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46)),
                  child: const Text('保存'),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

class _SheetFieldLabel extends StatelessWidget {
  const _SheetFieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: _subColor(context)),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.suffix = '节',
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final String suffix;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = _isDark(context);
    final line = dark ? AppColors.darkLine : _kLightDivider;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetFieldLabel(label),
        Container(
          height: 42,
          decoration: BoxDecoration(
            color: dark ? AppColors.darkCard : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: line),
          ),
          child: Row(children: [
            _stepButton(context, Icons.remove, value > min,
                () => onChanged(value - 1)),
            Expanded(
              child: Center(
                child: Text(
                  '$value$suffix',
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: _inkColor(context)),
                ),
              ),
            ),
            _stepButton(context, Icons.add, value < max,
                () => onChanged(value + 1)),
          ]),
        ),
      ],
    );
  }

  Widget _stepButton(
    BuildContext context,
    IconData icon,
    bool enabled,
    VoidCallback onTap,
  ) {
    return SizedBox(
      width: 38,
      height: 42,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Icon(
            icon,
            size: 17,
            color: enabled
                ? _inkColor(context)
                : _subColor(context).withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────── 本周调课弹层 ───────────────────────────

/// 调课弹层的返回值：周次 + 新的星期 / 起止节次。
typedef _MoveWeekDraft = ({int week, int day, int startSection, int endSection});

/// 「本周调课」弹层：把某门课在这一周挪到别的星期 / 节次。
///
/// 只收集「第几周 / 星期几 / 第几节」，真正的改数据由调用方
/// [CourseRepository.moveCourseThisWeek] 负责：
/// - 同步课：原位置这一周隐藏，新位置建一条只上这一周的副本，教务数据不动；
/// - 手工课：直接改这门课自身。
class _MoveWeekSheet extends StatefulWidget {
  const _MoveWeekSheet({
    required this.course,
    required this.initialWeek,
    required this.initialDay,
    required this.initialStart,
    required this.initialEnd,
  });

  final CourseBlock course;

  /// 默认周次 = 课表页当前浏览的那一周
  final int initialWeek;

  /// 课程原位置（星期 + 起止节次）
  final int initialDay;
  final int initialStart;
  final int initialEnd;

  @override
  State<_MoveWeekSheet> createState() => _MoveWeekSheetState();
}

class _MoveWeekSheetState extends State<_MoveWeekSheet> {
  late int _week;
  late int _day;
  late int _startSection;
  late int _endSection;

  /// 手工课直接改自身，文案要说明白；同步课强调「只影响这一周」
  bool get _isCustom =>
      CourseRepository.instance.isCustomCourse(widget.course);

  int get _totalWeeks => ScheduleSettings.instance.semester.totalWeeks;

  @override
  void initState() {
    super.initState();
    _week = widget.initialWeek.clamp(1, _totalWeeks).toInt();
    // 原位置也夹一下：脏数据（day=0 / 节次越界）不能把弹层渲染崩
    _day = widget.initialDay.clamp(1, _kDayCount).toInt();
    _startSection = widget.initialStart.clamp(1, kSectionCount).toInt();
    _endSection =
        widget.initialEnd.clamp(_startSection, kSectionCount).toInt();
  }

  void _submit() {
    Navigator.of(context).pop<_MoveWeekDraft>((
      week: _week,
      day: _day,
      startSection: _startSection,
      endSection: _endSection,
    ));
  }

  /// 一行「标签 · - 值 +」，周次 / 开始节 / 结束节共用
  Widget _counterRow({
    required String label,
    required String value,
    required VoidCallback? onDecrease,
    required VoidCallback? onIncrease,
  }) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox(
          width: 56,
          child: Text(label, style: TextStyle(fontSize: 12, color: sub)),
        ),
        const Spacer(),
        _RoundStepButton(icon: Icons.remove, onTap: onDecrease),
        SizedBox(
          width: 84,
          child: Text(
            value,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w700, color: ink),
          ),
        ),
        _RoundStepButton(icon: Icons.add, onTap: onIncrease),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    final totalWeeks = _totalWeeks;
    // 选中的这一周原课本来不上（例如临时补课）：提示会按补课处理
    final isMakeup = !_isCustom && !widget.course.activeIn(_week);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '本周调课',
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w700, color: ink),
            ),
            const SizedBox(height: 3),
            Text(
              _isCustom ? '直接修改这门手工课（所有周一起改）' : '只影响这一周，不改教务数据',
              style: TextStyle(fontSize: 11.5, color: sub),
            ),
            const SizedBox(height: 2),
            Text(
              '原位置：周${kWeekdayNames[widget.initialDay - 1]} '
              '第 ${widget.initialStart}-${widget.initialEnd} 节',
              style: TextStyle(fontSize: 11, color: sub),
            ),
            const SizedBox(height: 12),
            _counterRow(
              label: '周次',
              value: '第 $_week 周',
              onDecrease: _week > 1
                  ? () => setState(() => _week -= 1)
                  : null,
              onIncrease: _week < totalWeeks
                  ? () => setState(() => _week += 1)
                  : null,
            ),
            const SizedBox(height: 10),
            const _SheetFieldLabel('星期'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (var day = 1; day <= _kDayCount; day++)
                ChoiceChip(
                  label: Text(kWeekdayNames[day - 1]),
                  selected: _day == day,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _day = day),
                ),
            ]),
            const SizedBox(height: 10),
            const _SheetFieldLabel('节次'),
            _counterRow(
              label: '开始节',
              value: '第 $_startSection 节',
              onDecrease: _startSection > 1
                  ? () => setState(() {
                        _startSection -= 1;
                        if (_endSection < _startSection) {
                          _endSection = _startSection;
                        }
                      })
                  : null,
              onIncrease: _startSection < kSectionCount
                  ? () => setState(() {
                        _startSection += 1;
                        if (_endSection < _startSection) {
                          _endSection = _startSection;
                        }
                      })
                  : null,
            ),
            _counterRow(
              label: '结束节',
              value: '第 $_endSection 节',
              onDecrease: _endSection > 1
                  ? () => setState(() {
                        _endSection -= 1;
                        if (_startSection > _endSection) {
                          _startSection = _endSection;
                        }
                      })
                  : null,
              onIncrease: _endSection < kSectionCount
                  ? () => setState(() {
                        _endSection += 1;
                        if (_startSection > _endSection) {
                          _startSection = _endSection;
                        }
                      })
                  : null,
            ),
            if (isMakeup)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  '第 $_week 周原课不上，将按补课加到这一周',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.blue),
                ),
              ),
            const SizedBox(height: 10),
            Text(
              _isCustom
                  ? '调到：周${kWeekdayNames[_day - 1]} · '
                      '第 $_startSection-$_endSection 节'
                  : '调到：第 $_week 周 周${kWeekdayNames[_day - 1]} · '
                      '第 $_startSection-$_endSection 节',
              style: TextStyle(fontSize: 11.5, color: sub),
            ),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46)),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _submit,
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46)),
                  child: const Text('确定'),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// 调课弹层里的小圆按钮（- / +）；[onTap] 为 null 时禁用并变淡
class _RoundStepButton extends StatelessWidget {
  const _RoundStepButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = _isDark(context);
    final enabled = onTap != null;
    return SizedBox(
      width: 34,
      height: 34,
      child: Material(
        color: dark ? AppColors.darkCard : const Color(0xFFF1F2F4),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Icon(
            icon,
            size: 18,
            color: enabled
                ? _inkColor(context)
                : _subColor(context).withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────── 详情行 ───────────────────────────

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 40,
            child: Text(label,
                style: TextStyle(fontSize: 12, color: _subColor(context))),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                  fontSize: 13, height: 1.4, color: _inkColor(context)),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────── 分道数据 ───────────────────────────

class _PlacedCourse {
  _PlacedCourse({
    required this.course,
    required this.lane,
    required this.laneCount,
  });

  final CourseBlock course;
  final int lane;
  final int laneCount;
}

/// 未登录且没有任何课程时的空态：引导登录，同时说明可以手动加课
class _LoginPrompt extends StatelessWidget {
  const _LoginPrompt({required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final ink = _inkColor(context);
    final sub = _subColor(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_note_outlined, size: 46, color: sub),
            const SizedBox(height: 16),
            Text(
              '还没有课表',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink),
            ),
            const SizedBox(height: 10),
            Text(
              '登录教务系统后会自动同步课表\n也可以点右上角「＋」手动添加课程',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, height: 1.7, color: sub),
            ),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: onLogin,
              child: const Text('登录教务系统'),
            ),
          ],
        ),
      ),
    );
  }
}
