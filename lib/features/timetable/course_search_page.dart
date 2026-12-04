import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/course_repository.dart';
import '../../data/schedule_settings.dart';

/// 搜索结果：点中某门课后告诉课表页跳到哪一周、星期几
typedef SearchJump = ({int week, int day});

/// 周次摘要：把课程命中的周压缩成 `1-16周` / `3,5,7-9周` 这样的短文案。
///
/// 逐周用 [CourseBlock.activeIn] 判断，所以周次位掩码和单双周是同一套口径：
/// - 连续周压缩成 `a-b`，落单的周直接写数字；
/// - 多段之间用英文逗号连接，末尾统一加「周」；
/// - 单双周课程再补「单周 / 双周」后缀（以 [CourseBlock.parity] 为准）。
///
/// 一个周都不命中（异常数据）时返回「未设置」，不让界面出现光秃秃的「周」。
String courseWeekSummary(CourseBlock course) {
  final totalWeeks = ScheduleSettings.instance.semester.totalWeeks;
  final hits = <int>[];
  for (var week = 1; week <= totalWeeks; week++) {
    if (course.activeIn(week)) hits.add(week);
  }

  // 连续段压缩：segmentStart..segmentEnd 是当前正在累积的一段。
  final parts = <String>[];
  var segmentStart = 0;
  var segmentEnd = 0;
  for (final week in hits) {
    if (segmentStart == 0) {
      segmentStart = week;
      segmentEnd = week;
      continue;
    }
    if (week == segmentEnd + 1) {
      segmentEnd = week;
      continue;
    }
    parts.add(segmentStart == segmentEnd
        ? '$segmentStart'
        : '$segmentStart-$segmentEnd');
    segmentStart = week;
    segmentEnd = week;
  }
  if (segmentStart != 0) {
    parts.add(segmentStart == segmentEnd
        ? '$segmentStart'
        : '$segmentStart-$segmentEnd');
  }

  final base = parts.isEmpty ? '未设置' : '${parts.join(',')}周';
  return switch (course.parity) {
    WeekParity.odd => '$base 单周',
    WeekParity.even => '$base 双周',
    WeekParity.every => base,
  };
}

/// 点中课程后要跳到的「命中第一周」：
/// - 当前周就在上课 → 留在当前周（用户多数时候想看本周）；
/// - 否则取满足 [CourseBlock.activeIn] 的最小周；
/// - 一个周都不命中（异常数据）→ 用当前周兜底，保证跳转目标总是合法。
int courseFirstActiveWeek(CourseBlock course) {
  final settings = ScheduleSettings.instance;
  final current = settings.currentWeek();
  if (course.activeIn(current)) return current;
  for (var week = 1; week <= settings.semester.totalWeeks; week++) {
    if (course.activeIn(week)) return week;
  }
  return current;
}

/// 课程搜索页：按课程名 / 老师 / 教室 / 校区实时过滤当前课表。
///
/// 点中一条结果就把 [SearchJump] 带回课表页，由课表页负责翻周 / 翻到那一天。
/// 数据源与课表页同为 [CourseRepository.instance]（自动包含手工课、已隐藏的课
/// 不出现），本页只读、不缓存。
class CourseSearchPage extends StatefulWidget {
  const CourseSearchPage({super.key});

  @override
  State<CourseSearchPage> createState() => _CourseSearchPageState();
}

class _CourseSearchPageState extends State<CourseSearchPage> {
  final TextEditingController _controller = TextEditingController();

  /// 输入框里的原始文本。实时过滤时再 trim + 转小写，
  /// 这样「 高数 」和「高数」是同一个查询。
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 命中任一字段即算匹配：课程名 / 教师 / 教室 / 校区，不区分大小写。
  List<CourseBlock> _results(String keyword) {
    // 空关键词不做全量展示（一进页面就是几十条反而难找）。
    if (keyword.isEmpty) return const [];
    return CourseRepository.instance.courses
        .where((course) =>
            course.name.toLowerCase().contains(keyword) ||
            course.teacher.toLowerCase().contains(keyword) ||
            course.room.toLowerCase().contains(keyword) ||
            course.campus.toLowerCase().contains(keyword))
        .toList(growable: false);
  }

  void _clearQuery() {
    _controller.clear();
    setState(() => _query = '');
  }

  /// 把命中结果带回课表页；day 直接用课程自带的星期。
  void _jumpTo(CourseBlock course) {
    Navigator.of(context).pop<SearchJump>(
      (week: courseFirstActiveWeek(course), day: course.day),
    );
  }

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
        title: Text(
          '搜索课程',
          style: TextStyle(
              fontSize: 17, fontWeight: FontWeight.w700, color: ink),
        ),
        // 搜索框固定在标题下方，键盘弹出时也不会被结果列表挤走。
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(62),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 10),
            child: _buildSearchField(isDark, ink, sub),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: _buildBody(ink, sub),
      ),
    );
  }

  Widget _buildSearchField(bool isDark, Color ink, Color sub) {
    return TextField(
      controller: _controller,
      autofocus: true,
      textInputAction: TextInputAction.search,
      onChanged: (value) => setState(() => _query = value),
      // 键盘上的「搜索」键没有额外动作，收起键盘让结果区露出来即可。
      onSubmitted: (_) => FocusScope.of(context).unfocus(),
      style: TextStyle(fontSize: 14, color: ink),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: isDark ? AppColors.darkCard : Colors.white,
        hintText: '课程名 / 老师 / 教室 / 校区',
        hintStyle: TextStyle(fontSize: 13, color: sub),
        prefixIcon: Icon(Icons.search, size: 19, color: sub),
        prefixIconConstraints:
            const BoxConstraints(minWidth: 38, minHeight: 38),
        // 有内容才显示清除按钮，空输入框右边不堆图标。
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: '清除',
                icon: Icon(Icons.close, size: 18, color: sub),
                padding: EdgeInsets.zero,
                // 固定成 38×38：默认 48 的点击区会把输入框撑高
                constraints:
                    const BoxConstraints.tightFor(width: 38, height: 38),
                onPressed: _clearQuery,
              ),
        suffixIconConstraints:
            const BoxConstraints(minWidth: 38, minHeight: 38),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.blue),
        ),
      ),
    );
  }

  Widget _buildBody(Color ink, Color sub) {
    final keyword = _query.trim().toLowerCase();
    if (keyword.isEmpty) {
      return _buildEmptyState(sub, Icons.search,
          '输入课程名、老师或教室开始搜索');
    }
    final results = _results(keyword);
    if (results.isEmpty) {
      return _buildEmptyState(sub, Icons.search_off, '没有匹配的课程');
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 16),
      // 往下滑列表时顺手收起键盘，把屏幕让给结果。
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: results.length,
      itemBuilder: (context, index) {
        final course = results[index];
        return _CourseResultCard(
          course: course,
          ink: ink,
          sub: sub,
          onTap: () => _jumpTo(course),
        );
      },
    );
  }

  /// 空态：未输入 / 无结果共用，只有图标和文案不同。
  Widget _buildEmptyState(Color sub, IconData icon, String text) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 38, color: sub.withValues(alpha: 0.5)),
          const SizedBox(height: 10),
          Text(text, style: TextStyle(fontSize: 13, color: sub)),
        ],
      ),
    );
  }
}

/// 一条搜索结果：课程名 + 「本周」标签 / 教师 · 教室 · 校区 / 周几 + 周次摘要。
class _CourseResultCard extends StatelessWidget {
  const _CourseResultCard({
    required this.course,
    required this.ink,
    required this.sub,
    required this.onTap,
  });

  final CourseBlock course;
  final Color ink;
  final Color sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 「本周」标签：这门课本周真的上（单双周 / 周次掩码都算过）。
    final isThisWeek =
        course.activeIn(ScheduleSettings.instance.currentWeek());
    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  course.name.isEmpty ? '未命名课程' : course.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
              if (isThisWeek) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.blue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: const Text(
                    '本周',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.blue,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Text(_metaText, style: TextStyle(fontSize: 11.5, color: sub)),
          const SizedBox(height: 3),
          Text(
            '周${kWeekdayNames[course.day - 1]} ${course.sectionLabel} · '
            '${courseWeekSummary(course)}',
            style: TextStyle(fontSize: 11.5, color: sub),
          ),
        ],
      ),
    );
  }

  /// 第二行：教师 · 教室 · 校区，空项跳过；三项都空时给个占位，避免露空行。
  String get _metaText {
    final teacher = course.teacher.trim();
    final room = course.room.trim();
    final campus = course.campus.trim();
    final parts = <String>[
      if (teacher.isNotEmpty) teacher,
      if (room.isNotEmpty) room,
      if (campus.isNotEmpty) campus,
    ];
    return parts.isEmpty ? '未填写' : parts.join(' · ');
  }
}
