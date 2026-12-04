/// 课程与学期模型（M1 先把结构定下来，后面接真实接口时只换数据源）
enum WeekParity { every, odd, even }

class CourseBlock {
  const CourseBlock({
    required this.id,
    required this.name,
    required this.teacher,
    required this.room,
    required this.campus,
    required this.day,
    required this.startSection,
    required this.endSection,
    this.parity = WeekParity.every,
    this.weekMask,
    this.colorIndex,
  });

  final String id;
  final String name;
  final String teacher;
  final String room;
  final String campus;

  /// 1 = 周一 … 7 = 周日
  final int day;

  /// 节次，1..12（通大是 12 节）
  final int startSection;
  final int endSection;

  final WeekParity parity;

  /// 上课周次位掩码（bit0 = 第 1 周）。有值时优先于 [parity]。
  final int? weekMask;

  /// 0..5，为空时按课程名哈希取色
  final int? colorIndex;

  /// 复制一份并替换部分字段（本周调课 / 临时代课用）。
  ///
  /// [id] 与 [colorIndex] 原样保留：调课只是换个时间，仍然是同一门课。
  /// 需要把 [weekMask] 清空（回到按 [parity] 判断）时传 `clearWeekMask: true`。
  CourseBlock copyWith({
    String? name,
    String? teacher,
    String? room,
    String? campus,
    int? day,
    int? startSection,
    int? endSection,
    int? weekMask,
    WeekParity? parity,
    bool clearWeekMask = false,
  }) {
    return CourseBlock(
      id: id,
      name: name ?? this.name,
      teacher: teacher ?? this.teacher,
      room: room ?? this.room,
      campus: campus ?? this.campus,
      day: day ?? this.day,
      startSection: startSection ?? this.startSection,
      endSection: endSection ?? this.endSection,
      weekMask: clearWeekMask ? null : (weekMask ?? this.weekMask),
      parity: parity ?? this.parity,
      colorIndex: colorIndex,
    );
  }

  bool activeIn(int week) {
    if (weekMask != null) {
      if (week < 1 || week > 32) return false;
      return (weekMask! & (1 << (week - 1))) != 0;
    }
    switch (parity) {
      case WeekParity.odd:
        return week.isOdd;
      case WeekParity.even:
        return week.isEven;
      case WeekParity.every:
        return true;
    }
  }

  int get colorSlot {
    if (colorIndex != null) return colorIndex!;
    return name.codeUnits.fold<int>(0, (a, b) => a + b) % 6;
  }

  String get sectionLabel => startSection == endSection
      ? '第 $startSection 节'
      : '第 $startSection-$endSection 节';
}

/// 通大作息（来自教务系统节次接口）
class SectionTime {
  const SectionTime(this.start, this.end);
  final String start;
  final String end;
}

/// 12 节的出厂作息（来自教务系统节次接口）。
/// 运行时真正生效的作息在 ScheduleSettings.sectionTimes，这里只是默认值。
const List<SectionTime> kDefaultSectionTimes = [
  SectionTime('07:50', '08:30'),
  SectionTime('08:40', '09:20'),
  SectionTime('09:35', '10:15'),
  SectionTime('10:30', '11:10'),
  SectionTime('11:20', '12:00'),
  SectionTime('13:30', '14:10'),
  SectionTime('14:20', '15:00'),
  SectionTime('15:20', '16:00'),
  SectionTime('16:10', '16:50'),
  SectionTime('18:30', '19:10'),
  SectionTime('19:20', '20:00'),
  SectionTime('20:10', '20:50'),
];

/// 节次数（通大是 12 节；课程的 startSection/endSection 上限用它）
const int kSectionCount = 12;

/// 出厂学期设置：教务校历 2026-08-31 开学、共 19 周。
/// 运行时以 ScheduleSettings 为准，这里是「恢复默认」用的值。
const String kDefaultSemesterName = '2026-2027 学年第一学期';
final DateTime kDefaultSemesterStart = DateTime(2026, 8, 31);
const int kDefaultTotalWeeks = 19;

class Semester {
  const Semester({
    required this.name,
    required this.start,
    required this.totalWeeks,
  });

  final String name;

  /// 第一周的周一
  final DateTime start;
  final int totalWeeks;

  DateTime weekStart(int week) =>
      start.add(Duration(days: (week - 1) * 7));

  DateTime dateOf(int week, int day) =>
      weekStart(week).add(Duration(days: day - 1));

  /// 今天属于第几周（1 起，超出范围会被夹到 1..totalWeeks）
  int weekOf(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final monday = today.subtract(Duration(days: today.weekday - 1));
    final diff = monday.difference(start).inDays;
    final week = (diff / 7).floor() + 1;
    if (week < 1) return 1;
    if (week > totalWeeks) return totalWeeks;
    return week;
  }
}

const List<String> kWeekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

String twoDigits(int n) => n.toString().padLeft(2, '0');

/// 11.23 这种格式
String md(DateTime d) => '${d.month}.${twoDigits(d.day)}';
