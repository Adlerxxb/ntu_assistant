import 'dart:convert';

import '../../data/course.dart';
import 'ntu_models.dart';
import 'ntu_transport.dart';
import 'study_models.dart';
import 'zcd_parser.dart';

// 异常类已经搬到 ntu_transport.dart（桥接传输层也要抛同一组异常，避免循环 import）。
// 这里继续对外 export，保证 `import 'schools/ntu/ntu_api.dart'` 的老代码
// （empty_room_page.dart / course_repository.dart）不用改 import 就能拿到这些异常。
export 'ntu_transport.dart'
    show
        NtuApiException,
        NtuAuthExpiredException,
        NtuPermissionException,
        NtuProtocolException;

/// 正方教务系统（南通大学）HTTP 客户端 —— 纯数据层，不碰 UI。
///
/// 认证靠 WebView 登录后取出的 Cookie（`JSESSIONID=...`），
/// 查询类接口全部是 `POST + application/x-www-form-urlencoded`，
/// 并且必须带 `X-Requested-With: XMLHttpRequest`（缺了会返回 HTML 错误页）。
///
/// 「请求怎么发出去」委托给 [NtuTransport]：
/// - 默认用 [NtuHttpTransport]（Dart http，原实现）；
/// - 真机上学校 WAF 会拦 Dart http（HTTP 901、body 为空），此时上层注入
///   `NtuBridgeTransport`（WebView 内 JS fetch）即可绕开，本类逻辑完全不变。
///
/// 调用方需要处理三类异常：
/// - [NtuAuthExpiredException]：登录态失效，需要重新走 WebView 登录；
/// - [NtuPermissionException]：账号没有该功能权限（如 `gnmkdm` 功能号不对）；
/// - [NtuProtocolException]：返回不是预期格式（非 JSON / 结构变了 / 解析失败）。
class NtuApi {
  NtuApi({
    required this.baseUrl,
    required this.cookie,
    NtuTransport? transport,
  }) : _transport =
            transport ?? NtuHttpTransport(baseUrl: baseUrl, cookie: cookie);

  /// 例：`https://tdjw.ntu.edu.cn`（末尾带不带 `/` 都可以）
  final String baseUrl;

  /// WebView 登录后从 CookieManager 取出的完整 Cookie 串，如 `JSESSIONID=xxxx`
  final String cookie;

  /// 实际发请求的传输层：默认 Dart http，也可由上层注入 WebView 桥接。
  final NtuTransport _transport;

  /// 学生个人课表。
  ///
  /// `POST /jwglxt/kbcx/xskbcx_cxXsgrkb.html?gnmkdm=N253508`
  /// - [xnm] 学年起始年，`2026` 表示 2026-2027 学年
  /// - [xqm] 学期：`3`=第一学期，`12`=第二学期，`16`=短学期
  /// - [totalWeeks] 学期总周数，交给周次解析器展开（通大 19 周）
  Future<NtuTimetableResponse> fetchTimetable({
    String xnm = '2026',
    String xqm = '3',
    int totalWeeks = 19,
  }) async {
    final parsed = await _post(
      '/jwglxt/kbcx/xskbcx_cxXsgrkb.html',
      query: {'gnmkdm': 'N253508'},
      form: {'xnm': xnm, 'xqm': xqm},
    );
    final json = _expectMap(parsed);
    try {
      return NtuTimetableResponse.fromJson(json, totalWeeks: totalWeeks);
    } on NtuApiException {
      rethrow;
    } catch (error) {
      throw NtuProtocolException(
        '课表数据解析失败：$error；响应：${_snippet(parsed.text)}',
      );
    }
  }

  /// 12 节次与起止时间（App「上课时间」页的默认数据）。
  ///
  /// `POST /jwglxt/kbcx/xskbcx_cxRjc.html?gnmkdm=N253508`
  ///
  /// 返回项字段：`jcmc`（节次，如 `"1"`）、`qssj`（开始 `"07:50"`）、
  /// `jssj`（结束 `"08:30"`）。按 `jcmc` 数字升序转成 [SectionTime]，通常是 12 条。
  Future<List<SectionTime>> fetchSectionTimes({
    String xnm = '2026',
    String xqm = '3',
  }) async {
    final parsed = await _post(
      '/jwglxt/kbcx/xskbcx_cxRjc.html',
      query: {'gnmkdm': 'N253508'},
      form: {'xnm': xnm, 'xqm': xqm},
    );

    final decoded = parsed.decoded;
    final List<dynamic> rawItems;
    if (decoded is List) {
      rawItems = decoded;
    } else if (decoded is Map && decoded['items'] is List) {
      // 兜底：个别版本会包一层 items。
      rawItems = decoded['items'] as List;
    } else {
      throw NtuProtocolException('节次响应不是数组：${_snippet(parsed.text)}');
    }

    final indexed = <(int, SectionTime)>[];
    for (var i = 0; i < rawItems.length; i++) {
      final raw = rawItems[i];
      if (raw is! Map) {
        throw NtuProtocolException('第 ${i + 1} 条节次数据不是 JSON 对象');
      }
      final map = Map<String, dynamic>.from(raw);
      final number = _parseInt(map['jcmc']);
      final start = _trimToString(map['qssj']);
      final end = _trimToString(map['jssj']);
      if (number == null || start.isEmpty || end.isEmpty) {
        throw NtuProtocolException(
          '第 ${i + 1} 条节次数据缺少 jcmc/qssj/jssj：${_snippet(map.toString())}',
        );
      }
      indexed.add((number, SectionTime(start, end)));
    }

    indexed.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final item in indexed) item.$2];
  }

  /// 空闲教室查询（自动翻页拿全量）。
  ///
  /// `POST /jwglxt/cdjy/cdjy_cxKxcdlb.html?doType=query&gnmkdm=N2155`
  /// - [xnm] / [xqm]：学年 / 学期
  /// - [xqhId]：校区，`1`=啬园，`5`=启东
  /// - [week]：第几周（1 起），内部转成请求要的周次位掩码 `zcd`
  /// - [weekday]：星期 1..7
  /// - [section]：节次 1..12
  /// - [buildingId]：楼号 ID（表单字段 `lh`），空串 = 全部
  /// - [roomTypeId]：教室类别 ID（表单字段 `cdlb_id`），如 `2`=多媒体教室，空串 = 全部
  ///
  /// 只做转换，不做 `bz` / `sfkjy` 过滤，过滤交给上层决定。
  ///
  /// 分页：正方单页上限一般 100 条，所以 `showCount` 固定 100；第一页返回的
  /// `totalResult` 比本页条数多时，按 `currentPage + 1` 继续请求，最多
  /// [maxPages] 页（500 间）——防止接口把 `totalResult` 报错成天文数字时刷爆。
  /// 任意一页失败都按原异常类型向上抛（[NtuAuthExpiredException] /
  /// [NtuPermissionException] / [NtuProtocolException]），不返回半截结果。
  Future<List<NtuEmptyRoomItem>> fetchEmptyRooms({
    required String xnm,
    required String xqm,
    required String xqhId,
    required int week,
    required int weekday,
    required int section,
    String buildingId = '',
    String roomTypeId = '',
  }) async {
    // 请求里的 zcd 是位掩码：第 13 周 = 4096（1 << 12）。
    final weekMask = WeekPattern.maskOfWeek(week);

    const showCount = 100;
    const maxPages = 5;

    final rooms = <NtuEmptyRoomItem>[];
    // 接口若忽略 currentPage（一直回第一页），靠 roomNo 去重兜底，避免卡片重复。
    final seenRoomNos = <String>{};
    var total = 0;
    for (var page = 1; page <= maxPages; page++) {
      final parsed = await _post(
        '/jwglxt/cdjy/cdjy_cxKxcdlb.html',
        query: {'doType': 'query', 'gnmkdm': 'N2155'},
        form: {
          'xnm': xnm,
          'xqm': xqm,
          'xqh_id': xqhId,
          'cdlb_id': roomTypeId,
          'lh': buildingId,
          'cdmc': '',
          'qszws': '',
          'jszws': '',
          'sfbhkc': '',
          'jyfs': '0',
          'zcd': '$weekMask',
          'xqj': '$weekday',
          'jcd': '$section',
          'queryModel.showCount': '$showCount',
          'queryModel.currentPage': '$page',
          'queryModel.sortName': 'cdbh',
          'queryModel.sortOrder': 'asc',
          '_search': 'false',
          'nd': '${DateTime.now().millisecondsSinceEpoch}',
          'time': '0',
        },
      );

      final json = _expectMap(parsed);
      final rawItems = json['items'];
      if (rawItems is! List) {
        throw NtuProtocolException(
          '空教室响应第 $page 页的 items 不是数组：${_snippet(parsed.text)}',
        );
      }
      // totalResult 只认第一页的：后面页即使给也是过滤后的数，不能当断点。
      // 解析不出总数时退化成「本页拿完就结束」，和旧版单页行为一致。
      if (page == 1) {
        total = _parseInt(json['totalResult']) ?? rawItems.length;
      }

      var added = 0;
      for (final room in _parseEmptyRoomItems(rawItems, page: page)) {
        final roomNo = room.roomNo.trim();
        if (roomNo.isNotEmpty && !seenRoomNos.add(roomNo)) continue;
        rooms.add(room);
        added++;
      }

      // 三种收尾：本页没有新数据（空页 / 重复页）/ 已凑够 totalResult / 到页数上限。
      if (added == 0 || rooms.length >= total) break;
    }
    return rooms;
  }

  /// 解析一页空教室 `items[]`；单条结构不对整页失败，按协议错误抛出。
  List<NtuEmptyRoomItem> _parseEmptyRoomItems(
    List<dynamic> rawItems, {
    required int page,
  }) {
    final rooms = <NtuEmptyRoomItem>[];
    for (var i = 0; i < rawItems.length; i++) {
      final raw = rawItems[i];
      if (raw is! Map) {
        throw NtuProtocolException('第 $page 页第 ${i + 1} 条空教室数据不是 JSON 对象');
      }
      try {
        rooms.add(NtuEmptyRoomItem.fromJson(Map<String, dynamic>.from(raw)));
      } on NtuApiException {
        rethrow;
      } catch (error) {
        throw NtuProtocolException(
          '第 $page 页第 ${i + 1} 条空教室数据解析失败：$error',
        );
      }
    }
    return rooms;
  }

  /// 学生成绩查询。
  ///
  /// `POST /jwglxt/cjcx/cjcx_cxXsgrcj.html?doType=query&gnmkdm=N305005`
  /// - [xnm] 学年起始年（`2026` = 2026-2027 学年）
  /// - [xqm] 学期：`3`=第一学期，`12`=第二学期
  /// - [pageSize] 单页条数（正方单页上限一般 100）
  ///
  /// 返回 `{"items":[...],"totalResult":"N"}`。目前实测 `items` 为空（学期还没出分），
  /// 字段名也还没确认，解析交给 [NtuGradeItem.fromJson] 容错：单条解析失败跳过，
  /// 只有「响应不是 JSON 对象 / `items` 不是数组」才抛 [NtuProtocolException]。
  Future<List<NtuGradeItem>> fetchGrades({
    String xnm = '2026',
    String xqm = '3',
    int pageSize = 100,
  }) async {
    final showCount = pageSize > 0 ? pageSize : 100;
    final rawItems = await _fetchPagedItems(
      path: '/jwglxt/cjcx/cjcx_cxXsgrcj.html',
      query: const {'doType': 'query', 'gnmkdm': 'N305005'},
      label: '成绩',
      formOf: (page) => {
        'xnm': xnm,
        'xqm': xqm,
        'sfzgcj': '',
        'cxbkjgcj': '',
        'kcbj': '',
        'pkey': '',
        '_search': 'false',
        'nd': '${DateTime.now().millisecondsSinceEpoch}',
        'queryModel.showCount': '$showCount',
        'queryModel.currentPage': '$page',
        'queryModel.sortName': '',
        'queryModel.sortOrder': 'asc',
        'time': '0',
      },
    );

    final grades = <NtuGradeItem>[];
    for (final raw in rawItems) {
      try {
        grades.add(NtuGradeItem.fromJson(raw));
      } catch (_) {
        // 单条脏数据跳过，不影响整批；模型本身不抛异常，这里是最后一道保险。
      }
    }
    return grades;
  }

  /// 学生考试安排查询。
  ///
  /// `POST /jwglxt/kwgl/kscx_cxXsksxxIndex.html?doType=query&gnmkdm=N358105`
  /// 参数 / 返回结构与 [fetchGrades] 一致（目前实测 `items` 也为空）。
  /// 单条解析失败跳过；响应结构不对抛 [NtuProtocolException]。
  Future<List<NtuExamItem>> fetchExams({
    String xnm = '2026',
    String xqm = '3',
    int pageSize = 100,
  }) async {
    final showCount = pageSize > 0 ? pageSize : 100;
    final rawItems = await _fetchPagedItems(
      path: '/jwglxt/kwgl/kscx_cxXsksxxIndex.html',
      query: const {'doType': 'query', 'gnmkdm': 'N358105'},
      label: '考试',
      formOf: (page) => {
        'xnm': xnm,
        'xqm': xqm,
        'ksmcdmb_id': '',
        'kch': '',
        'kc': '',
        'ksrq': '',
        'kkbm_id': '',
        '_search': 'false',
        'nd': '${DateTime.now().millisecondsSinceEpoch}',
        'queryModel.showCount': '$showCount',
        'queryModel.currentPage': '$page',
        'queryModel.sortName': '',
        'queryModel.sortOrder': 'asc',
        'time': '1',
      },
    );

    final exams = <NtuExamItem>[];
    for (final raw in rawItems) {
      try {
        exams.add(NtuExamItem.fromJson(raw));
      } catch (_) {
        // 同上：单条坏数据跳过，不整批失败。
      }
    }
    return exams;
  }

  /// 释放底层传输层（HTTP 连接池 / 隐藏 WebView）。
  ///
  /// 故意保持 `void` 返回：调用点都是 `dispose` / `unbind` 的同步收尾。
  /// [NtuTransport.close] 约定幂等，重复释放是安全的。
  void close() {
    _transport.close();
  }

  // ---------------------------------------------------------------------------
  // 内部实现
  // ---------------------------------------------------------------------------

  /// 统一 POST：发请求交给 [NtuTransport]（拼 URL / 请求头 / 超时 / UTF-8 解码），
  /// 这里只做响应语义判断：登录页识别 → 3xx → 非 2xx → JSON 解码。
  Future<_ParsedResponse> _post(
    String path, {
    Map<String, String>? query,
    Map<String, String>? form,
  }) async {
    // 注意：「Cookie 为空 = 登录过期」的快速判断已经挪到 NtuHttpTransport.post()
    // 里。桥接传输层不读这里传入的 cookie（它用 WebView 自己的 Cookie 存储），
    // 如果在这一层一刀切，WebView 已登录但 cookie 串为空时会误抛 AuthExpired。
    final result = await _transport.post(
      path,
      query: query ?? const <String, String>{},
      form: form ?? const <String, String>{},
    );
    final text = result.text;
    _throwIfKnownError(text);
    // 3xx 说明没被 http 自动跟随，实际是「重定向到登录页」（文档 §0）。
    if (result.statusCode >= 300 && result.statusCode < 400) {
      throw NtuAuthExpiredException(
        '登录态已失效（HTTP ${result.statusCode} 重定向），请重新登录',
      );
    }
    if (result.statusCode < 200 || result.statusCode >= 300) {
      throw NtuProtocolException('HTTP ${result.statusCode}：${_snippet(text)}');
    }

    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw NtuProtocolException('响应不是合法 JSON：${_snippet(text)}');
    }
    return _ParsedResponse(text: text, decoded: decoded);
  }

  /// 登录页 / 无权限是 HTTP 200 + HTML 或字符串，必须在 JSON 解码前识别。
  void _throwIfKnownError(String text) {
    if (text.contains('login_slogin') ||
        text.contains('还没有登录') ||
        text.contains('用户登录')) {
      throw const NtuAuthExpiredException();
    }
    if (text.contains('没有访问权限')) {
      throw const NtuPermissionException();
    }
  }

  Map<String, dynamic> _expectMap(_ParsedResponse parsed) {
    final decoded = parsed.decoded;
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw NtuProtocolException('响应不是 JSON 对象：${_snippet(parsed.text)}');
  }

  /// 成绩 / 考试共用的分页抓取：返回每页 `items[]` 里能当作对象的原始条目。
  ///
  /// - 第一页 `items` 为空 → 直接返回空列表（这两种查询目前实际上就是空）；
  /// - `totalResult` 比已拿到的多时继续翻页，最多 3 页（成绩一般几十条，
  ///   接口把总数报错成天文数字时也不会刷爆）；
  /// - 整个响应不是 Map / `items` 不是数组 → 抛 [NtuProtocolException]；
  ///   `items` 里的单个元素不是对象视为「单条解析失败」，跳过。
  Future<List<Map<String, dynamic>>> _fetchPagedItems({
    required String path,
    required Map<String, String> query,
    required String label,
    required Map<String, String> Function(int page) formOf,
  }) async {
    const maxPages = 3;
    final items = <Map<String, dynamic>>[];
    var total = 0;

    for (var page = 1; page <= maxPages; page++) {
      final parsed = await _post(path, query: query, form: formOf(page));
      final json = _expectMap(parsed);
      final rawItems = json['items'];
      if (rawItems is! List) {
        throw NtuProtocolException(
          '$label响应第 $page 页的 items 不是数组：${_snippet(parsed.text)}',
        );
      }
      if (rawItems.isEmpty) break;

      // totalResult 只认第一页的；解析不出来就退化成「本页拿完就结束」。
      if (page == 1) {
        total = _parseInt(json['totalResult']) ?? rawItems.length;
      }

      var added = 0;
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        items.add(Map<String, dynamic>.from(raw));
        added++;
      }

      // 本页没有可用数据 / 已凑够 totalResult → 结束。
      if (added == 0 || items.length >= total) break;
    }
    return items;
  }

  /// 响应前 200 字符（压平换行，方便塞进异常 message）。
  static String _snippet(String text) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.length <= 200) return flat;
    return '${flat.substring(0, 200)}…';
  }

  static int? _parseInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    final text = value.toString().trim();
    final direct = int.tryParse(text);
    if (direct != null) return direct;
    final match = RegExp(r'\d+').firstMatch(text);
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  static String _trimToString(Object? value) =>
      value == null ? '' : value.toString().trim();
}

class _ParsedResponse {
  const _ParsedResponse({required this.text, required this.decoded});

  final String text;
  final Object? decoded;
}
