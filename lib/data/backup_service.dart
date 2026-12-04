import 'dart:convert';

import 'course.dart';
import 'course_repository.dart';
import 'local_course_store.dart';
import 'schedule_settings.dart';

/// 备份码里标识 App 的字段值。
const String kBackupAppId = 'ntu_assistant';

/// 备份数据格式版本。加字段时升版本号，旧版本仍要能读。
const int kBackupVersion = 1;

/// 导出为「备份码」文本（带格式化的 JSON）。
///
/// 内容只有本机设置 + 手工数据，**不含**学号 / 姓名 / Cookie / 教务课表缓存。
String buildBackupCode({
  required Map<String, dynamic> localCourseJson,
  required Map<String, dynamic> scheduleJson,
}) {
  final payload = <String, dynamic>{
    'app': kBackupAppId,
    'version': kBackupVersion,
    'exportedAt': _formatTimestamp(DateTime.now()),
    'localCourses': localCourseJson,
    'schedule': scheduleJson,
  };
  // 带缩进的 JSON 更好人工辨认；解析侧不依赖缩进。
  return const JsonEncoder.withIndent('  ').convert(payload);
}

/// 备份码摘要（数量、学期名等），用于恢复前给用户确认。
class BackupPreview {
  const BackupPreview({
    this.customCount = 0,
    this.hiddenCount = 0,
    this.weeklySkipCount = 0,
    this.semesterName = '',
    this.semesterStart = '',
    this.totalWeeks = 0,
    this.versionSupported = true,
    this.error,
    Map<String, dynamic>? localCourseJson,
    Map<String, dynamic>? scheduleJson,
  })  : _localCourseJson = localCourseJson,
        _scheduleJson = scheduleJson;

  /// 手工课门数
  final int customCount;

  /// 被隐藏的同步课程条数
  final int hiddenCount;

  /// 「本周调课」跳过记录的周次总数
  final int weeklySkipCount;

  /// 学期名称
  final String semesterName;

  /// 开学日期（第一周周一），'yyyy-MM-dd'
  final String semesterStart;

  /// 总周数
  final int totalWeeks;

  /// 版本是否受支持（version <= [kBackupVersion]）
  final bool versionSupported;

  /// 解析失败原因；为 null 表示解析成功
  final String? error;

  /// 解析出的本机手工数据（[applyBackup] 用；解析失败时为 null）
  final Map<String, dynamic>? _localCourseJson;

  /// 解析出的学期 / 作息设置（[applyBackup] 用；解析失败时为 null）
  final Map<String, dynamic>? _scheduleJson;

  /// 解析成功（没有错误）
  bool get isValid => error == null;
}

/// 解析备份码（不落盘、不改状态）；解析失败把原因放到 [BackupPreview.error]。
///
/// 容错策略：JSON 语法 / 顶层结构 / app 标记 / 版本号这几项校验失败直接返回
/// 中文错误；两个数据块只要求是 JSON 对象，块内字段走各自的逐字段容错
/// （坏字段保留本机当前值，单条脏记录跳过）。
BackupPreview parseBackupCode(String code) {
  final text = code.trim();
  if (text.isEmpty) {
    return const BackupPreview(error: '备份码是空的，没有可恢复的内容');
  }

  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    return const BackupPreview(
      error: '不是有效的 JSON 文本，请确认备份码复制完整（包括开头和结尾）',
    );
  }
  if (decoded is! Map) {
    return const BackupPreview(error: '备份码格式不对：内容不是 JSON 对象');
  }
  final root = decoded.cast<String, dynamic>();

  if (root['app'] != kBackupAppId) {
    return const BackupPreview(error: '这不是本 App 的备份码（缺少 app 标记）');
  }

  final version = _parseVersion(root['version']);
  if (version == null) {
    return const BackupPreview(error: '备份码缺少版本号，无法确认格式');
  }
  if (version > kBackupVersion) {
    return BackupPreview(
      versionSupported: false,
      error: '备份码来自更新版本的 App（v$version），'
          '当前 App 只支持到 v$kBackupVersion，请升级后再恢复',
    );
  }
  if (version < 1) {
    return BackupPreview(error: '备份码版本号不正确（v$version）');
  }

  final localRaw = root['localCourses'];
  if (localRaw is! Map) {
    return const BackupPreview(error: '备份码里缺少本机数据（localCourses）');
  }
  final scheduleRaw = root['schedule'];
  if (scheduleRaw is! Map) {
    return const BackupPreview(error: '备份码里缺少学期设置（schedule）');
  }
  final localCourseJson = localRaw.cast<String, dynamic>();
  final scheduleJson = scheduleRaw.cast<String, dynamic>();

  final LocalCourseState local;
  try {
    local = LocalCourseState.fromJson(localCourseJson);
  } catch (_) {
    return const BackupPreview(error: '备份码里的本机手工数据格式不正确');
  }

  var weeklySkipCount = 0;
  for (final weeks in local.weeklySkips.values) {
    weeklySkipCount += weeks.length;
  }

  return BackupPreview(
    customCount: local.custom.length,
    hiddenCount: local.hiddenIds.length,
    weeklySkipCount: weeklySkipCount,
    semesterName: _parseSemesterName(scheduleJson),
    semesterStart: _parseSemesterStart(scheduleJson),
    totalWeeks: _parseTotalWeeks(scheduleJson),
    versionSupported: true,
    localCourseJson: localCourseJson,
    scheduleJson: scheduleJson,
  );
}

/// 真正恢复：把解析出的 JSON 应用回数据层。
///
/// 两个数据层各自负责持久化与通知 UI；这里只保证顺序（先本机课表，再学期设置）。
/// [preview] 校验失败（有 [BackupPreview.error] 或版本不支持）时抛 [ArgumentError]。
Future<void> applyBackup(BackupPreview preview, {required String code}) async {
  if (!preview.versionSupported) {
    throw ArgumentError(preview.error ?? '备份码版本不受支持');
  }
  if (preview.error != null) {
    throw ArgumentError(preview.error!);
  }

  var localCourseJson = preview._localCourseJson;
  var scheduleJson = preview._scheduleJson;
  if (localCourseJson == null || scheduleJson == null) {
    // 兼容调用方自己构造的 preview：以 code 为准重新解析一次，避免拿到空数据。
    final reparsed = parseBackupCode(code);
    if (reparsed.error != null) throw ArgumentError(reparsed.error!);
    localCourseJson = reparsed._localCourseJson;
    scheduleJson = reparsed._scheduleJson;
  }
  if (localCourseJson == null || scheduleJson == null) {
    throw ArgumentError('备份码内容不完整，无法恢复');
  }

  await CourseRepository.instance.importLocalBackup(localCourseJson);
  await ScheduleSettings.instance.applyBackup(scheduleJson);
}

// ── 解析辅助（全部容错，不抛异常） ──

int? _parseVersion(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

/// 学期名缺失时用本机当前值兜底：恢复时坏字段本来就保留当前值，提示与实际一致。
String _parseSemesterName(Map<String, dynamic> json) {
  final value = json['semesterName'];
  if (value is String && value.trim().isNotEmpty) return value.trim();
  return ScheduleSettings.instance.semesterName;
}

/// 开学日期缺失 / 非法时用本机当前值兜底，格式统一成 'yyyy-MM-dd'。
String _parseSemesterStart(Map<String, dynamic> json) {
  final value = json['semesterStart'];
  if (value is String) {
    final parsed = DateTime.tryParse(value.trim());
    if (parsed != null) return _formatDate(parsed);
  }
  return _formatDate(ScheduleSettings.instance.semesterStart);
}

int _parseTotalWeeks(Map<String, dynamic> json) {
  final value = json['totalWeeks'];
  final int? weeks;
  if (value is num) {
    weeks = value.toInt();
  } else if (value is String) {
    weeks = int.tryParse(value.trim());
  } else {
    weeks = null;
  }
  if (weeks == null) return ScheduleSettings.instance.totalWeeks;
  return weeks
      .clamp(ScheduleSettings.minTotalWeeks, ScheduleSettings.maxTotalWeeks)
      .toInt();
}

/// `2026-12-03T22:45:00+08:00`（本地时间 + 时区偏移）
String _formatTimestamp(DateTime time) {
  final offset = time.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  final offsetHours = twoDigits(minutes ~/ 60);
  final offsetMinutes = twoDigits(minutes % 60);
  return '${time.year.toString().padLeft(4, '0')}-${twoDigits(time.month)}-'
      '${twoDigits(time.day)}T${twoDigits(time.hour)}:'
      '${twoDigits(time.minute)}:${twoDigits(time.second)}'
      '$sign$offsetHours:$offsetMinutes';
}

/// `2026-08-31`（本地日历日，不带时区）
String _formatDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${twoDigits(date.month)}-'
    '${twoDigits(date.day)}';
