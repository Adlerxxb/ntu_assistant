import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'course.dart';

/// 学期与作息设置（运行时可改，存 SecureStorage）。
///
/// 全项目的「第几周 / 每节几点」都从这里取：
/// - 课表页、空教室页、我的页一律用 [currentWeek]（把人工 [weekOffset] 算进去）；
/// - 系统日历写入用 [semester] 的开学日期和 [sectionTimes] 的起止时刻。
///
/// 改完 [update] / [resetToDefault] 会 notifyListeners，AppShell 监听后整棵树
/// 重建，四处引用自然同步。
class ScheduleSettings extends ChangeNotifier {
  ScheduleSettings._();

  static final ScheduleSettings instance = ScheduleSettings._();

  /// SecureStorage 里的键。改 JSON 结构时请一起升版本号。
  static const _storageKey = 'ntu.schedule.v1';

  /// Web 端没有 keystore，本类退化为内存设置（刷新即丢，但本次会话内仍可改）。
  ///
  /// 和 SessionStore 一样不写 `const FlutterSecureStorage()`，少一个版本耦合点。
  final FlutterSecureStorage _storage = FlutterSecureStorage();

  /// 总周数的合法区间（「学期设置」里的步进器同款范围）
  static const minTotalWeeks = 1;
  static const maxTotalWeeks = 30;

  /// 人工周次校正的合法区间：跨设备/教务校历不准时用，别让它被误改到很离谱。
  static const maxWeekOffset = 8;

  bool _loaded = false;

  /// 是否已经读过本地存储（没读过时页面会先按默认值渲染）。
  bool get loaded => _loaded;

  /// 学期名称
  String semesterName = kDefaultSemesterName;

  /// 学期开始日（第一周周一）
  DateTime semesterStart = kDefaultSemesterStart;

  /// 总周数
  int totalWeeks = kDefaultTotalWeeks;

  /// 当前周人工校正（-8..8）：跨设备 / 教务校历不准时用
  int weekOffset = 0;

  /// 12 节次作息
  List<SectionTime> sectionTimes = List<SectionTime>.of(kDefaultSectionTimes);

  /// 由当前设置构造的 Semester（name 用 [semesterName]）
  Semester get semester =>
      Semester(name: semesterName, start: semesterStart, totalWeeks: totalWeeks);

  /// 当前周 = 按开学日期算出的周 + [weekOffset]，夹在 1..[totalWeeks]
  ///
  /// 这是全项目唯一的「第几周」口径：课表、空教室、我的页、今日高亮都用它。
  int currentWeek([DateTime? now]) =>
      (semester.weekOf(now ?? DateTime.now()) + weekOffset)
          .clamp(1, totalWeeks)
          .toInt();

  /// 读本地设置。解析失败保持默认值，绝不向外抛（坏数据不能把 App 卡在启动）。
  Future<void> load() async {
    if (kIsWeb) {
      _loaded = true;
      notifyListeners();
      return;
    }
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) applyJson(decoded);
      }
    } catch (_) {
      // 读不到 / JSON 坏了 / 字段类型不对：保持默认值即可
    }
    _loaded = true;
    notifyListeners();
  }

  /// 写回本地。Web 端只改内存；写失败也不抛（下次启动回默认值而已）。
  Future<void> save() async {
    notifyListeners();
    if (kIsWeb) return;
    try {
      await _storage.write(
        key: _storageKey,
        value: jsonEncode(exportBackup()),
      );
    } catch (_) {
      // 存不进 SecureStorage 不阻塞用户改设置
    }
  }

  /// 学期 / 作息设置的 JSON（给备份用，键名与本地持久化格式一致）。
  Map<String, dynamic> exportBackup() => <String, dynamic>{
        'semesterName': semesterName,
        'semesterStart': _formatDate(semesterStart),
        'totalWeeks': totalWeeks,
        'weekOffset': weekOffset,
        'sectionTimes': sectionTimes
            .map((time) => <String>[time.start, time.end])
            .toList(growable: false),
      };

  /// 从备份 JSON 覆盖式恢复学期 / 作息设置。
  ///
  /// 逐字段容错：哪一项缺失或格式不对就保留当前值，不抛异常；完成后写回本地。
  Future<void> applyBackup(Map<String, dynamic> json) async {
    applyJson(json);
    await save();
  }

  /// 改设置并持久化。[name] 为空串时忽略，[times] 为空列表时忽略。
  Future<void> update({
    DateTime? start,
    int? totalWeeks,
    int? weekOffset,
    String? name,
    List<SectionTime>? times,
  }) async {
    if (name != null) {
      final trimmed = name.trim();
      if (trimmed.isNotEmpty) semesterName = trimmed;
    }
    if (start != null) {
      semesterStart = DateTime(start.year, start.month, start.day);
    }
    if (totalWeeks != null) {
      this.totalWeeks = totalWeeks.clamp(minTotalWeeks, maxTotalWeeks).toInt();
    }
    if (weekOffset != null) {
      this.weekOffset =
          weekOffset.clamp(-maxWeekOffset, maxWeekOffset).toInt();
    }
    if (times != null && times.isNotEmpty) {
      sectionTimes = List<SectionTime>.of(times);
    }
    await save();
  }

  /// 恢复出厂设置（教务校历 + 默认作息 + 无人工校正）
  Future<void> resetToDefault() async {
    semesterName = kDefaultSemesterName;
    semesterStart = kDefaultSemesterStart;
    totalWeeks = kDefaultTotalWeeks;
    weekOffset = 0;
    sectionTimes = List<SectionTime>.of(kDefaultSectionTimes);
    await save();
  }

  // ── 持久化序列化（逐字段容错：哪一项坏了就保留该项当前值） ──

  /// 把 JSON 里的字段逐项应用到当前设置；坏字段跳过，不抛异常。
  ///
  /// 启动读本地存储和「从备份恢复」共用这一份解析规则，避免两边口径不一致。
  void applyJson(Map<String, dynamic> json) {
    final name = json['semesterName'];
    if (name is String && name.trim().isNotEmpty) semesterName = name.trim();

    final start = _parseDate(json['semesterStart']);
    if (start != null) semesterStart = start;

    final weeks = _parseInt(json['totalWeeks']);
    if (weeks != null) {
      totalWeeks = weeks.clamp(minTotalWeeks, maxTotalWeeks).toInt();
    }

    final offset = _parseInt(json['weekOffset']);
    if (offset != null) {
      weekOffset = offset.clamp(-maxWeekOffset, maxWeekOffset).toInt();
    }

    final times = _parseSectionTimes(json['sectionTimes']);
    if (times != null) sectionTimes = times;
  }

  static DateTime? _parseDate(Object? value) {
    if (value is! String) return null;
    final parsed = DateTime.tryParse(value.trim());
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  static int? _parseInt(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  /// 只接受恰好 [kSectionCount] 组合法的 `HH:mm`：
  /// 数量不对或某一节格式错就整体退回默认作息，避免页面上出现半套时间。
  static List<SectionTime>? _parseSectionTimes(Object? value) {
    if (value is! List || value.length != kSectionCount) return null;
    final result = <SectionTime>[];
    for (final item in value) {
      if (item is! List || item.length < 2) return null;
      final start = _parseTime(item[0]);
      final end = _parseTime(item[1]);
      if (start == null || end == null) return null;
      result.add(SectionTime(start, end));
    }
    return result;
  }

  /// `HH:mm` 校验，顺便补零（`7:5` → `07:05`），保证字符串比较就是时间先后。
  static String? _parseTime(Object? value) {
    if (value is! String) return null;
    final parts = value.trim().split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return '${twoDigits(hour)}:${twoDigits(minute)}';
  }

  /// `2026-08-31`（本地日历日，不带时区）
  static String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${twoDigits(date.month)}-${twoDigits(date.day)}';
}
