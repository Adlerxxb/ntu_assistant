import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/schedule_settings.dart';
import '../web/school_web_page.dart';
import 'semester_calendar_page.dart';

/// 教务处官网首页（通知公告在首页）。
const String _jwcUrl = 'https://jwc.ntu.edu.cn/';

/// 常用入口外链。**URL 待确认，改这里即可**（改完不用动页面其它代码）。
///
/// 学校没有公开的稳定外链清单，这几个域名是按「教务 / 门户 / 图书馆 / 一卡通」
/// 的常见命名推测的；上线前逐条点一遍，哪条不对就改这个列表。
const List<({String label, String url})> _links = [
  (label: '教务系统网页版', url: 'https://tdjw.ntu.edu.cn/'),
  (label: '智慧通大', url: 'https://ehall.ntu.edu.cn/'),
  (label: '图书馆', url: 'https://lib.ntu.edu.cn/'),
  (label: '一卡通', url: 'https://ecard.ntu.edu.cn/'),
];

/// 「校园事务」Tab：校历 / 教务通知 / 请假说明 / 常用入口外链。
///
/// 作为 [IndexedStack] 里的一页使用，**不套 Scaffold**；外站一律用
/// [SchoolWebPage] 打开（Android/iOS 内嵌 WebView，Web 端显示可复制地址），
/// 校历则完全由本地的「学期设置」计算，不联网。
class CampusPage extends StatefulWidget {
  const CampusPage({super.key});

  @override
  State<CampusPage> createState() => _CampusPageState();
}

class _CampusPageState extends State<CampusPage> {
  @override
  void initState() {
    super.initState();
    // 校历卡上的学期名称 / 开学日期 / 总周数都直接读设置：改完「学期设置」
    // 这里要跟着变。AppShell 也会整树重建，这里再挂一次，单独复用时也不漏刷。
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

  Future<void> _openCalendar() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const SemesterCalendarPage()),
    );
  }

  Future<void> _openWeb(String url, String title) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => SchoolWebPage(url: url, title: title)),
    );
  }

  /// 请假不在教务系统里：只做说明，不打开任何网页。
  Future<void> _explainLeave() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('请假'),
        content: const Text('请假不在教务系统里，请打开今日校园 App 办理；后续版本再考虑接入。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final semester = ScheduleSettings.instance.semester;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          Text(
            '校园事务',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: ink,
            ),
          ),
          const SizedBox(height: 12),

          // 校历：本地由「学期设置」算，不联网
          AppCard(
            onTap: _openCalendar,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '校历',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        semester.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${_dateText(semester.start)} 开学 · 共 ${semester.totalWeeks} 周',
                        style: TextStyle(fontSize: 11.5, color: sub),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, size: 16, color: sub),
              ],
            ),
          ),

          // 教务通知：教务处官网首页
          AppCard(
            onTap: () => _openWeb(_jwcUrl, '教务通知'),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '教务通知',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '教务处官网 · 通知公告',
                        style: TextStyle(fontSize: 11.5, color: sub),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, size: 16, color: sub),
              ],
            ),
          ),

          // 请假：只讲清楚「去哪办」，不跳网页
          AppCard(
            onTap: _explainLeave,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '请假',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '在『今日校园』App 里办理',
                        style: TextStyle(fontSize: 11.5, color: sub),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, size: 16, color: sub),
              ],
            ),
          ),

          // 常用入口分组：都走内嵌 WebView，断网时由 WebView 自己显示错误页
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 6, 2, 7),
            child: Text(
              '常用入口',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: sub,
              ),
            ),
          ),
          _GroupCard(
            rows: [
              for (final link in _links)
                _RowData(
                  link.label,
                  _hostOf(link.url),
                  () => _openWeb(link.url, link.label),
                ),
            ],
          ),

          const SizedBox(height: 2),
          Text(
            '外链页面内容由学校维护，本 App 只做入口。',
            style: TextStyle(fontSize: 11, height: 1.6, color: sub),
          ),
        ],
      ),
    );
  }

  /// 只显示域名，右边栏不至于太长（完整地址在 WebView 地址栏里）。
  static String _hostOf(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? url : host;
  }
}

/// 2026.08.31
String _dateText(DateTime date) =>
    '${date.year}.${twoDigits(date.month)}.${twoDigits(date.day)}';

class _RowData {
  const _RowData(this.label, this.value, this.onTap);
  final String label;
  final String value;
  final VoidCallback onTap;
}

/// 分组卡：一张卡片里排多行，行间淡分隔线（照「我的」页的样式）。
class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.rows});

  final List<_RowData> rows;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final line = isDark ? AppColors.darkLine : AppColors.lightLine;

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: rows[i].onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                decoration: BoxDecoration(
                  border: i == rows.length - 1
                      ? null
                      : Border(bottom: BorderSide(color: line)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        rows[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      rows[i].value,
                      style: TextStyle(fontSize: 11.5, color: sub),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 16, color: sub),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
