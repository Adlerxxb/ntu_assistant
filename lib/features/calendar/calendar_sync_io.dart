import 'package:device_calendar/device_calendar.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../data/course.dart';
import '../../data/schedule_settings.dart';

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

/// 把课表写进系统默认日历，靠日历自己的提醒响（不需要 App 后台保活）。
///
/// 约定：
/// - 事件标题统一以 `【通大课表】` 开头，用来识别「哪些事件是我们写的」；
/// - 每次同步：先把新课表**全部写成功**，再删掉带标记的旧事件。中途失败会回滚
///   本次新写入的事件并保留旧课表，避免写到一半把用户日历里的课表清空；
/// - 每条事件带一个 VALARM 提醒（课前 X 分钟）。
class CalendarSyncService {
  static bool get isSupported => true;

  static const titlePrefix = '【通大课表】';

  /// 单次最多写多少条，防止异常数据把日历刷爆
  static const maxEvents = 2000;

  final DeviceCalendarPlugin _plugin = DeviceCalendarPlugin();
  bool _tzReady = false;
  tz.Location? _schoolLocation;

  void _ensureTimezone() {
    if (_tzReady) return;
    tzdata.initializeTimeZones();
    // 校内课表按东八区（北京时间）排课。这里显式固定上课时区，并用它直接构造
    // TZDateTime，这样即使手机系统时区不是东八区（比如出国），写进日历的
    // 仍是「北京时间 07:50」对应的那个绝对时刻，上课时刻不会错。
    final location = tz.getLocation('Asia/Shanghai');
    tz.setLocalLocation(location);
    _schoolLocation = location;
    _tzReady = true;
  }

  Future<Calendar?> _defaultCalendar() async {
    final result = await _plugin.retrieveCalendars();
    if (!result.isSuccess) {
      throw CalendarSyncException('读取手机日历列表失败：${_errorText(result)}');
    }
    final calendars = (result.data ?? const <Calendar>[])
        .where((c) => c.isReadOnly != true && (c.id?.isNotEmpty ?? false))
        .toList();
    if (calendars.isEmpty) return null;
    for (final calendar in calendars) {
      if (calendar.isDefault == true) return calendar;
    }
    return calendars.first;
  }

  Future<bool> _ensurePermission() async {
    final has = await _plugin.hasPermissions();
    if (has.isSuccess && (has.data ?? false)) return true;
    final requested = await _plugin.requestPermissions();
    return requested.isSuccess && (requested.data ?? false);
  }

  /// 覆盖式写入：先写新事件，全部成功后再删旧事件。
  ///
  /// [onProgress] 在写入阶段回调（已成功条数, 计划总数），用于界面显示进度。
  Future<CalendarSyncResult> replaceTimetable({
    required List<CourseBlock> courses,
    required int totalWeeks,
    required DateTime semesterStart,
    required int minutesBefore,
    void Function(int done, int total)? onProgress,
  }) async {
    _ensureTimezone();
    if (!await _ensurePermission()) {
      throw const CalendarSyncException('没有日历权限，请在系统设置里允许「通大课表」访问日历');
    }
    final calendar = await _defaultCalendar();
    final calendarId = calendar?.id;
    if (calendar == null || calendarId == null) {
      throw const CalendarSyncException('这台设备上没有可写入的日历，请先在日历 App 里添加一个日历');
    }

    final expected = _countEvents(courses, totalWeeks);
    if (expected == 0) {
      // 不能拿空课表去「覆盖」：那会把用户日历里已有的课表清空。
      throw const CalendarSyncException(
        '没有可写入的课程（课表为空，或周次不在本学期内），'
        '先在「我的 → 同步教务处数据」同步一次；只想清空请用「清除日历里的课表」',
      );
    }
    if (expected > maxEvents) {
      throw CalendarSyncException(
        '要写入 $expected 条事件，超过上限 $maxEvents 条，已中止（避免刷爆日历）',
      );
    }

    // 先记下旧事件，等新课表全部写成功后再删（写失败不能把用户的日历清空）。
    final oldTagged = await _taggedEvents(calendarId);

    // 作息在「上课时间」里可改：写入前取一次快照，避免中途改设置导致前后不一致。
    final sectionTimes = ScheduleSettings.instance.sectionTimes;

    final createdIds = <String>[];
    onProgress?.call(0, expected);
    try {
      for (final course in courses) {
        if (!_isValidCourse(course)) continue;
        for (var week = 1; week <= totalWeeks; week++) {
          if (!course.activeIn(week)) continue;
          final sectionStart = sectionTimes[course.startSection - 1].start;
          final sectionEnd = sectionTimes[course.endSection - 1].end;
          final event = Event(
            calendarId,
            title: '$titlePrefix${course.name} · ${course.room}',
            description: '教师：${course.teacher}\n'
                '节次：${course.sectionLabel}（$sectionStart-$sectionEnd）\n'
                '校区：${course.campus}\n'
                '周次：第 $week 周',
            location: course.room,
            start: _at(course, week, semesterStart, sectionStart),
            end: _at(course, week, semesterStart, sectionEnd),
          );
          event.reminders = <Reminder>[Reminder(minutes: minutesBefore)];
          final result = await _plugin.createOrUpdateEvent(event);
          if (result == null || !result.isSuccess) {
            throw CalendarSyncException(
              '写入「${course.name}」第 $week 周失败：${_errorText(result)}',
            );
          }
          final eventId = result.data;
          if (eventId != null && eventId.isNotEmpty) {
            createdIds.add(eventId);
          }
          onProgress?.call(createdIds.length, expected);
        }
      }
    } catch (_) {
      // 回滚本次已写入的新事件，旧课表保持不动；回滚失败也没关系，
      // 这些事件标题带标记，下次同步会被识别并清掉。
      for (final eventId in createdIds) {
        try {
          await _plugin.deleteEvent(calendarId, eventId);
        } catch (_) {
          // 忽略：残留事件会在下一次同步时清掉。
        }
      }
      rethrow;
    }

    // 新课表都写成功了，再清理旧事件（跳过本次新建的）。
    final newIds = createdIds.toSet();
    var deleted = 0;
    for (final event in oldTagged) {
      final eventId = event.eventId;
      if (eventId == null || newIds.contains(eventId)) continue;
      final removed = await _plugin.deleteEvent(calendarId, eventId);
      // deleteEvent 的 isSuccess 只看 data 是否为 null，data == false 也算「成功」，
      // 所以这里必须同时判 data，否则删除失败也会被算进已删除条数。
      if (removed.isSuccess && removed.data == true) deleted++;
    }

    return CalendarSyncResult(
      created: createdIds.length,
      deleted: deleted,
      calendarName: calendar.name,
    );
  }

  /// 删掉本 App 写进日历的所有事件
  Future<int> clearTimetable() async {
    if (!await _ensurePermission()) {
      throw const CalendarSyncException('没有日历权限，请先在系统设置里授权');
    }
    final calendar = await _defaultCalendar();
    final calendarId = calendar?.id;
    if (calendarId == null) return 0;
    final tagged = await _taggedEvents(calendarId);
    var deleted = 0;
    for (final event in tagged) {
      final eventId = event.eventId;
      if (eventId == null) continue;
      final removed = await _plugin.deleteEvent(calendarId, eventId);
      if (removed.isSuccess && removed.data == true) deleted++;
    }
    return deleted;
  }

  /// 取出标题带 [titlePrefix] 的本 App 事件（只读，不删）。
  Future<List<Event>> _taggedEvents(String calendarId) async {
    final now = DateTime.now();
    // 前后各放宽一年，覆盖跨年学期（例如 9 月开学、次年 1 月才结课）。
    final result = await _plugin.retrieveEvents(
      calendarId,
      RetrieveEventsParams(
        startDate: DateTime(now.year - 1, 1, 1),
        endDate: DateTime(now.year + 1, 12, 31),
      ),
    );
    if (!result.isSuccess) {
      throw CalendarSyncException('读取日历事件失败：${_errorText(result)}');
    }
    return (result.data ?? const <Event>[])
        .where((event) {
          final title = event.title;
          return title != null &&
              title.startsWith(titlePrefix) &&
              (event.eventId?.isNotEmpty ?? false);
        })
        .toList();
  }

  String _errorText(Result<Object?>? result) {
    if (result == null) return '插件没有返回结果';
    if (result.errors.isEmpty) return '未知错误';
    return result.errors.map((e) => e.errorMessage).join('；');
  }

  /// 计划写入的事件总数（和 [replaceTimetable] 的循环条件保持一致）。
  static int _countEvents(List<CourseBlock> courses, int totalWeeks) {
    var count = 0;
    for (final course in courses) {
      if (!_isValidCourse(course)) continue;
      for (var week = 1; week <= totalWeeks; week++) {
        if (course.activeIn(week)) count++;
      }
    }
    return count;
  }

  /// 数据兜底：星期 / 节次越界的课程直接跳过，别让 `sectionTimes[x-1]` 抛 RangeError。
  static bool _isValidCourse(CourseBlock course) =>
      course.day >= 1 &&
      course.day <= 7 &&
      course.startSection >= 1 &&
      course.endSection <= ScheduleSettings.instance.sectionTimes.length &&
      course.startSection <= course.endSection;

  /// 第 [week] 周、星期 [course.day]、时刻 [hhmm]（如 `07:50`）对应的「学校时区」时间。
  ///
  /// 日期用 `DateTime.utc(year, month, day + offset)` 做纯日历加法（按日历日推进，
  /// 跨月 / 跨年 / 夏令时都不会像 `add(Duration(days: n))` 那样偏一个小时）；
  /// 时刻则直接按 [tz.Location]（东八区）构造，不依赖手机系统时区。
  tz.TZDateTime _at(
    CourseBlock course,
    int week,
    DateTime semesterStart,
    String hhmm,
  ) {
    final parts = hhmm.split(':');
    final hour = int.tryParse(parts.first) ?? 8;
    final minute = parts.length > 1 ? int.tryParse(parts.last) ?? 0 : 0;
    // 日历加法用 UTC 的 DateTime 做（只借它算「年月日」，不涉及任何时区换算，
    // 也不会因为夏令时跳变把日期算偏），再按学校时区构造 TZDateTime。
    final date = DateTime.utc(
      semesterStart.year,
      semesterStart.month,
      semesterStart.day + (week - 1) * 7 + (course.day - 1),
    );
    return tz.TZDateTime(
      _schoolLocation ?? tz.local,
      date.year,
      date.month,
      date.day,
      hour,
      minute,
    );
  }
}
