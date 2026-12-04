import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/schedule_settings.dart';

/// 校历：按「学期设置」把每一周的起止日期列出来。
///
/// 全部本地计算（[Semester.weekStart] + 6 天），不发任何请求；「本周」按
/// [ScheduleSettings.currentWeek] 判断，和课表 / 空教室 / 我的页是同一口径。
class SemesterCalendarPage extends StatefulWidget {
  const SemesterCalendarPage({super.key});

  @override
  State<SemesterCalendarPage> createState() => _SemesterCalendarPageState();
}

class _SemesterCalendarPageState extends State<SemesterCalendarPage> {
  @override
  void initState() {
    super.initState();
    // 学期设置改了（开学日期 / 总周数）：页面还在栈里时也立刻按新设置重算。
    ScheduleSettings.instance.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    ScheduleSettings.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final line = isDark ? AppColors.darkLine : AppColors.lightLine;
    final settings = ScheduleSettings.instance;
    final semester = settings.semester;
    // 1..totalWeeks 的每一周，用开学日期逐周加 7 天算起始日
    final currentWeek = settings.currentWeek();

    return Scaffold(
      appBar: AppBar(title: const Text('校历')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
          children: [
            // 学期信息
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    semester.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${_dateText(semester.start)} 开学 · 共 ${semester.totalWeeks} 周',
                    style: TextStyle(fontSize: 11.5, height: 1.5, color: sub),
                  ),
                ],
              ),
            ),
            // 口径说明：校历和周次都来自学期设置，不是抓教务系统的
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
              child: Text(
                '日期由『学期设置』决定；如果和教务校历差一周，去 我的→学期设置 调整。',
                style: TextStyle(fontSize: 11, height: 1.6, color: sub),
              ),
            ),
            // 每一周一行，行间淡分隔线
            Container(
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkCard : AppColors.lightCard,
                borderRadius: BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (int week = 1; week <= semester.totalWeeks; week++)
                    _buildWeekRow(
                      week: week,
                      start: semester.weekStart(week),
                      isCurrent: week == currentWeek,
                      isLast: week == semester.totalWeeks,
                      ink: ink,
                      sub: sub,
                      line: line,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 一行一周：主行 `第 N 周`，副行 `08.31 – 09.06`。
  ///
  /// 本周（[ScheduleSettings.currentWeek]）左侧加蓝色竖条 + 蓝字 + 「本周」标签；
  /// 非本周用透明竖条占位，保证两种状态的文字左边距一致、切换时不左右跳。
  Widget _buildWeekRow({
    required int week,
    required DateTime start,
    required bool isCurrent,
    required bool isLast,
    required Color ink,
    required Color sub,
    required Color line,
  }) {
    // 一周 7 天：周一到周日 = 周首 + 0..6 天
    final end = start.add(const Duration(days: 6));
    final weekColor = isCurrent ? AppColors.blue : ink;
    final dateColor = isCurrent ? AppColors.blue : sub;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isCurrent ? AppColors.blue.withValues(alpha: 0.06) : null,
        border: Border(
          left: BorderSide(
            color: isCurrent ? AppColors.blue : Colors.transparent,
            width: 3,
          ),
          bottom: isLast ? BorderSide.none : BorderSide(color: line),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '第 $week 周',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight:
                        isCurrent ? FontWeight.w700 : FontWeight.w600,
                    color: weekColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${_md(start)} – ${_md(end)}',
                  style: TextStyle(fontSize: 11.5, color: dateColor),
                ),
              ],
            ),
          ),
          if (isCurrent)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.blue.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(99),
              ),
              child: const Text(
                '本周',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.blue,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 09.01：周次行用两位月 + 两位日，和校历排版对齐。
String _md(DateTime date) => '${twoDigits(date.month)}.${twoDigits(date.day)}';

/// 2026.08.31
String _dateText(DateTime date) =>
    '${date.year}.${twoDigits(date.month)}.${twoDigits(date.day)}';
