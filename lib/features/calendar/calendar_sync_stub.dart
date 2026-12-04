import '../../data/course.dart';

/// 同步结果
class CalendarSyncResult {
  const CalendarSyncResult({
    required this.created,
    required this.deleted,
    this.calendarName,
  });

  final int created;
  final int deleted;
  final String? calendarName;
}

class CalendarSyncException implements Exception {
  const CalendarSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Web 端占位：浏览器没有日历 API
class CalendarSyncService {
  static bool get isSupported => false;

  Future<CalendarSyncResult> replaceTimetable({
    required List<CourseBlock> courses,
    required int totalWeeks,
    required DateTime semesterStart,
    required int minutesBefore,
    void Function(int done, int total)? onProgress,
  }) async {
    throw const CalendarSyncException('Web 版不支持系统日历，请用手机运行');
  }

  Future<int> clearTimetable() async {
    throw const CalendarSyncException('Web 版不支持系统日历，请用手机运行');
  }
}
