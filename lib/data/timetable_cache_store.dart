// 课表本地缓存：只保存课程本身（课程名 / 教师 / 教室 / 星期节次 / 上课周次等），
// 不保存学号、姓名、Cookie 等任何学生个人信息；用途是冷启动时先显示上次同步的课表。
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'course.dart';
import 'local_course_store.dart';

/// 课表缓存（只存课程本身，不含学号 / 姓名 / Cookie）。
///
/// 目的：冷启动时先把上次同步的课表画出来，不用等教务系统响应；
/// 是否过期由 [cachedAt] 判断（超过 12 小时才在后台刷新，见
/// `CourseRepository.autoSyncInterval`）。
class TimetableCache {
  const TimetableCache({
    required this.courses,
    required this.cachedAt,
    this.xnm = '',
    this.xqm = '',
  });

  /// 同步下来的课程（只含画课表需要的字段，见 `courseToJson`）。
  final List<CourseBlock> courses;

  /// 写入缓存的时刻（即上次同步成功的时间，本地时间）。
  final DateTime cachedAt;

  /// 同步时用的学年（如 `2026`）；空串表示未知。
  final String xnm;

  /// 同步时用的学期（`3` / `12` / `16`）；空串表示未知。
  final String xqm;
}

/// 课表缓存仓库：用 SecureStorage 存一份 JSON。
///
/// 存储结构：
/// ```json
/// {"cachedAt":"2026-12-04T19:50:00","xnm":"2026","xqm":"3","courses":[{...}, ...]}
/// ```
///
/// 隐私：只序列化 [CourseBlock] 的课表字段（课程 id / 名称 / 教师 / 教室 /
/// 校区 / 星期 / 节次 / 周次掩码 / 配色），**不写学号、姓名、Cookie、成绩**
/// 等任何学生个人信息。键名带 v1，改 JSON 结构时一起升级版本号。
///
/// 容错：读不到 / JSON 坏了 / 关键字段类型不对一律返回 null（不抛异常）；
/// 单条课程坏了只跳过那一条；课程为空视为「没有缓存」，下次启动会联网刷新。
///
/// Web 端没有 keystore，退化为静态内存缓存（刷新页面即丢），和项目其它 store 一致。
class TimetableCacheStore {
  TimetableCacheStore({FlutterSecureStorage? storage})
      : _storage = storage ?? FlutterSecureStorage();

  /// SecureStorage 键名（v1）
  static const String _key = 'ntu.timetableCache.v1';

  final FlutterSecureStorage _storage;

  /// Web 端的内存兜底（浏览器里没有 keystore，但本次页面会话里还能用）
  static TimetableCache? _memory;

  /// 读缓存：没有缓存 / 内容不可用时返回 null，绝不向外抛。
  Future<TimetableCache?> load() async {
    if (kIsWeb) return _memory;
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return _decode(decoded);
    } catch (_) {
      // 读不到 / 不是合法 JSON：当作没有缓存，下次启动联网刷新
      return null;
    }
  }

  /// 写缓存：失败不抛（只是下次启动少一份缓存，不影响本次同步和显示）。
  Future<void> save(TimetableCache cache) async {
    _memory = cache;
    if (kIsWeb) return;
    try {
      await _storage.write(key: _key, value: jsonEncode(_encode(cache)));
    } catch (_) {
      // 存不进 SecureStorage 不阻塞同步
    }
  }

  /// 清缓存（解绑 / 清除本机全部数据时调用）。
  Future<void> clear() async {
    _memory = null;
    if (kIsWeb) return;
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      // 删不掉也不影响流程：内存里的课表已经清了
    }
  }

  // ── JSON 序列化（逐项容错） ──

  static Map<String, dynamic> _encode(TimetableCache cache) => <String, dynamic>{
        // 本地时间，不带时区后缀：`2026-12-04T19:50:00`
        'cachedAt': _formatDateTime(cache.cachedAt),
        'xnm': cache.xnm,
        'xqm': cache.xqm,
        'courses': cache.courses.map(courseToJson).toList(growable: false),
      };

  /// 解析整份缓存；关键字段（cachedAt / courses）不可用时返回 null。
  static TimetableCache? _decode(Map<dynamic, dynamic> json) {
    final cachedAt = _parseDateTime(json['cachedAt']);
    final coursesRaw = json['courses'];
    if (cachedAt == null || coursesRaw is! List) return null;

    final courses = <CourseBlock>[];
    for (final item in coursesRaw) {
      if (item is! Map) continue;
      final course = courseFromJson(Map<String, dynamic>.from(item));
      if (course == null) continue;
      // 手工篡改 / 旧版本写入的脏数据可能让课表布局越界，画不进网格的直接跳过
      if (!_isPlaceable(course)) continue;
      courses.add(course);
    }
    // 一条课都没有等于没有缓存：让下次启动走联网刷新，而不是显示一张空网格
    if (courses.isEmpty) return null;

    return TimetableCache(
      courses: courses,
      cachedAt: cachedAt,
      xnm: _parseText(json['xnm']),
      xqm: _parseText(json['xqm']),
    );
  }

  /// 课程能不能画进课表网格：星期 1..7、节次 1..[kSectionCount] 且起止不倒置。
  static bool _isPlaceable(CourseBlock course) {
    if (course.day < 1 || course.day > 7) return false;
    if (course.startSection < 1 || course.startSection > kSectionCount) {
      return false;
    }
    if (course.endSection < course.startSection ||
        course.endSection > kSectionCount) {
      return false;
    }
    return true;
  }

  /// 只接受字符串字段；其它类型当空串（学年学期缺失不影响课表显示）。
  static String _parseText(Object? value) =>
      value is String ? value.trim() : '';

  /// `2026-12-04T19:50:00`（本地时间，无时区后缀，和存储格式配对）
  static String _formatDateTime(DateTime time) =>
      '${time.year.toString().padLeft(4, '0')}-'
      '${twoDigits(time.month)}-${twoDigits(time.day)}'
      'T${twoDigits(time.hour)}:${twoDigits(time.minute)}:'
      '${twoDigits(time.second)}';

  /// 解析缓存时间；没有时区后缀时按本地时间处理（[DateTime.tryParse] 的默认行为）。
  static DateTime? _parseDateTime(Object? value) {
    if (value is! String) return null;
    final raw = value.trim();
    if (raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }
}
