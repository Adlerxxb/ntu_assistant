import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'course.dart';

/// 本地「手工课表」状态：
/// - custom：用户自己加的课（补课/调课/自习等）
/// - hiddenIds：被用户从课表里删掉的「教务同步课程」id（不删源数据，只隐藏）
/// - calendarDirty：课表被改过、系统日历还是旧的，需要重新写入
/// - weeklySkips：本周调课用，原课在指定周次不显示（不改教务数据）
class LocalCourseState {
  const LocalCourseState({
    this.custom = const <CourseBlock>[],
    this.hiddenIds = const <String>{},
    this.calendarDirty = false,
    this.weeklySkips = const <String, Set<int>>{},
  });

  /// 从持久化 / 备份用的 JSON 还原。
  ///
  /// 顶层容器类型不对时抛 [FormatException]，由调用方决定「回默认值」还是「提示用户」；
  /// 数组里的单条脏数据只跳过，不影响其它记录。
  factory LocalCourseState.fromJson(Map<String, dynamic> json) {
    final customRaw = json['custom'];
    final hiddenRaw = json['hiddenIds'];
    final skipsRaw = json['weeklySkips'];
    if (customRaw != null && customRaw is! List) {
      throw const FormatException('custom 不是数组');
    }
    if (hiddenRaw != null && hiddenRaw is! List) {
      throw const FormatException('hiddenIds 不是数组');
    }
    if (skipsRaw != null && skipsRaw is! Map) {
      throw const FormatException('weeklySkips 不是对象');
    }
    return LocalCourseState(
      custom: (customRaw as List<dynamic>? ?? <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(courseFromJson)
          .whereType<CourseBlock>()
          .toList(),
      hiddenIds: (hiddenRaw as List<dynamic>? ?? <dynamic>[])
          .whereType<String>()
          .toSet(),
      calendarDirty: json['calendarDirty'] == true,
      weeklySkips: _weeklySkipsFromJson(skipsRaw),
    );
  }

  final List<CourseBlock> custom;
  final Set<String> hiddenIds;
  final bool calendarDirty;

  /// 课程 id -> 需要隐藏的周次集合（本周调课用：原课在这些周不显示）
  final Map<String, Set<int>> weeklySkips;

  /// 序列化为持久化 / 备份用的 JSON（键名与 [LocalCourseStore] 的存储格式一致）。
  Map<String, dynamic> toJson() => <String, dynamic>{
        'custom': custom.map(courseToJson).toList(),
        'hiddenIds': hiddenIds.toList(),
        'calendarDirty': calendarDirty,
        'weeklySkips': weeklySkips.map(
          (id, weeks) => MapEntry(id, weeks.toList()..sort()),
        ),
      };

  LocalCourseState copyWith({
    List<CourseBlock>? custom,
    Set<String>? hiddenIds,
    bool? calendarDirty,
    Map<String, Set<int>>? weeklySkips,
  }) {
    return LocalCourseState(
      custom: custom ?? this.custom,
      hiddenIds: hiddenIds ?? this.hiddenIds,
      calendarDirty: calendarDirty ?? this.calendarDirty,
      weeklySkips: weeklySkips ?? this.weeklySkips,
    );
  }

  /// 反序列化「按周跳过」：整体类型不对就当空；单条里非数字 / 越界周次直接丢掉。
  ///
  /// 周次只保留 1..60（学期总周数上限 30，60 是给副本周次掩码留的余量）：
  /// 1 << 63 之外的位移会溢出，这里先把脏数据挡掉。
  static Map<String, Set<int>> _weeklySkipsFromJson(Object? raw) {
    if (raw is! Map) return const <String, Set<int>>{};
    final result = <String, Set<int>>{};
    raw.forEach((key, value) {
      if (key is! String || value is! List) return;
      final weeks = <int>{};
      for (final item in value) {
        if (item is! num) continue;
        final week = item.toInt();
        if (week < 1 || week > 60) continue;
        weeks.add(week);
      }
      // 空集合没有意义（等于没跳过），不占存储
      if (weeks.isNotEmpty) result[key] = weeks;
    });
    return result;
  }
}

// ---------------------------------------------------------------------------
// 课程 JSON 工具（LocalCourseState 与课表缓存共用同一份序列化规则）
// ---------------------------------------------------------------------------

/// 把一门课序列化成持久化 / 备份用的 JSON。
///
/// 只包含画课表需要的字段（id / 名称 / 教师 / 教室 / 校区 / 星期 / 节次 /
/// 周次掩码 / 配色），**不含学号、姓名等学生个人信息**，所以课表缓存也能复用；
/// 键名与 [LocalCourseStore] 的存储格式保持一致，改字段时两边一起生效。
Map<String, dynamic> courseToJson(CourseBlock c) => <String, dynamic>{
      'id': c.id,
      'name': c.name,
      'teacher': c.teacher,
      'room': c.room,
      'campus': c.campus,
      'day': c.day,
      'start': c.startSection,
      'end': c.endSection,
      'weekMask': c.weekMask,
      'colorIndex': c.colorIndex,
    };

/// 从 JSON 还原一门课；字段缺失 / 类型不对时返回 null（单条脏数据不影响整份列表）。
///
/// 和 [courseToJson] 配对使用；不做业务范围校验（星期 / 节次是否越界由调用方
/// 按自己的场景判断）。
CourseBlock? courseFromJson(Map<String, dynamic> j) {
  try {
    return CourseBlock(
      id: j['id'] as String,
      name: j['name'] as String,
      teacher: (j['teacher'] as String?) ?? '',
      room: (j['room'] as String?) ?? '',
      campus: (j['campus'] as String?) ?? '啬园',
      day: (j['day'] as num).toInt(),
      startSection: (j['start'] as num).toInt(),
      endSection: (j['end'] as num).toInt(),
      weekMask: (j['weekMask'] as num?)?.toInt(),
      colorIndex: (j['colorIndex'] as num?)?.toInt(),
    );
  } catch (_) {
    return null;
  }
}

/// 用 SecureStorage 存（不新增依赖；Web 端退化为内存存储，刷新即丢）
class LocalCourseStore {
  LocalCourseStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'ntu.localCourses.v1';

  final FlutterSecureStorage _storage;

  /// Web 端的内存兜底（浏览器里没有 keystore，但页面里还能用）
  static LocalCourseState _memory = const LocalCourseState();

  Future<LocalCourseState> load() async {
    if (kIsWeb) return _memory;
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return const LocalCourseState();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const LocalCourseState();
      return LocalCourseState.fromJson(decoded);
    } catch (_) {
      return const LocalCourseState();
    }
  }

  Future<void> save(LocalCourseState state) async {
    _memory = state;
    if (kIsWeb) return;
    try {
      await _storage.write(key: _key, value: jsonEncode(state.toJson()));
    } catch (_) {
      // 写不进去只会导致下次启动丢手工课，不阻塞
    }
  }
}
