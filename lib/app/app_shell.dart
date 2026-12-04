import 'package:flutter/material.dart';

import '../data/schedule_settings.dart';
import '../features/campus/campus_page.dart';
import '../features/placeholder_page.dart';
import '../features/profile/profile_page.dart';
import '../features/study/study_page.dart';
import '../features/timetable/timetable_page.dart';
import 'day_ticker.dart';
import 'theme.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // 跨天/回前台时整棵树重建，让「我的」等页面里 build 期计算的
    // 第几周、今天日期等跟着更新。
    DayTicker.instance.addListener(_onDayChanged);
    // 「学期设置 / 上课时间」改完也要整棵树重建：课表、空教室、我的页、
    // 日历写入都从 ScheduleSettings 取值，重建一次就全部生效。
    ScheduleSettings.instance.addListener(_onScheduleChanged);
  }

  @override
  void dispose() {
    ScheduleSettings.instance.removeListener(_onScheduleChanged);
    DayTicker.instance.removeListener(_onDayChanged);
    super.dispose();
  }

  void _onDayChanged() {
    if (mounted) setState(() {});
  }

  void _onScheduleChanged() {
    if (mounted) setState(() {});
  }

  /// 每次 build 都重新构造页面实例（故意不用 const）：
  /// const widget 会被框架判定为「没变化」而跳过重建，设置改完页面就不会刷新。
  List<Widget> _buildPages() => [
        TimetablePage(),
        StudyPage(),
        PlaceholderPage(
          title: '通大攻略',
          icon: Icons.explore_outlined,
          description: '校历、地图、办事指南\n外链聚合，配置化生成',
        ),
        // 校园事务：校历 / 教务通知 / 请假说明 / 常用入口外链。
        // 和其它页一样不写 const（见上面注释）：整页的学期名、总周数都在
        // build 期从 ScheduleSettings 取，设置改完要能跟着重建。
        CampusPage(),
        ProfilePage(),
      ];

  static const _tabs = <({String label, IconData icon})>[
    (label: '课表', icon: Icons.calendar_month_outlined),
    (label: '学习', icon: Icons.menu_book_outlined),
    (label: '攻略', icon: Icons.explore_outlined),
    (label: '校园事务', icon: Icons.grid_view_outlined),
    (label: '我的', icon: Icons.person_outline),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _buildPages()),
      bottomNavigationBar: _BottomNav(
        index: _index,
        tabs: _tabs,
        onChanged: (i) => setState(() => _index = i),
      ),
    );
  }
}

class _BottomNav extends StatelessWidget {
  const _BottomNav({
    required this.index,
    required this.tabs,
    required this.onChanged,
  });

  final int index;
  final List<({String label, IconData icon})> tabs;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sub = isDark ? AppColors.darkSub : const Color(0xFFA5ABB6);
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF15181D) : const Color(0xFFFBFBFC),
        border: Border(
          top: BorderSide(color: isDark ? AppColors.darkLine : AppColors.lightLine),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              for (int i = 0; i < tabs.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onChanged(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          tabs[i].icon,
                          size: 21,
                          color: i == index ? AppColors.blue : sub,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tabs[i].label,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: i == index ? FontWeight.w700 : FontWeight.w400,
                            color: i == index ? ink : sub,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
