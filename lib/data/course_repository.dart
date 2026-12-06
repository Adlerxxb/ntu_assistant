import 'dart:async';

import 'package:flutter/foundation.dart';

import '../schools/ntu/bridge_transport.dart';
import '../schools/ntu/ntu_api.dart';
import '../schools/ntu/ntu_models.dart';
import '../schools/ntu/ntu_transport.dart';
import '../schools/ntu/study_models.dart';
import 'course.dart';
import 'local_course_store.dart';
import 'schedule_settings.dart';
import 'session_store.dart';
import 'timetable_cache_store.dart';

/// 一次同步的结果（给 UI 提示用）
class SyncResult {
  const SyncResult({
    required this.courseCount,
    this.studentName,
  });

  final int courseCount;
  final String? studentName;
}

/// 一次「本周调课」的结果，撤销时按它还原。
class MoveWeekResult {
  const MoveWeekResult({
    required this.courseId,
    required this.createdId,
    required this.week,
    required this.oldDay,
    required this.oldStartSection,
    required this.oldEndSection,
  });

  /// 原课 id（手工课就是它自己）
  final String courseId;

  /// 新建的「只上这一周」副本 id；手工课直接改自身时为 null
  final String? createdId;

  /// 被调走的周次
  final int week;

  /// 原位置（手工课撤销时改回去；同步课本就有记录，留着更直观）
  final int oldDay;
  final int oldStartSection;
  final int oldEndSection;
}

/// 课程数据仓库：所有页面唯一的数据源。
///
/// 合并三层数据：
/// 1. 教务系统同步来的课程（只读）；
/// 2. 用户手工添加的课程（补课/自习，可编辑删除）；
/// 3. 被用户隐藏的同步课程（只记录 id，不删源数据）。
///
/// 另有「本周调课」：同步课在某一周被挪走后，原课该周靠 [_weeklySkips] 隐藏，
/// 新位置是一条只上这一周的手工副本 —— 教务数据本身不动。
///
/// 课表缓存：同步成功的课表会存一份在本机（[TimetableCacheStore]），启动时先显示
/// 上次的课表，只有缓存超过 [autoSyncInterval]（12 小时）或用户手动同步才联网。
class CourseRepository extends ChangeNotifier {
  CourseRepository({
    NtuApi? api,
    SessionStore? store,
    LocalCourseStore? localStore,
    TimetableCacheStore? cacheStore,
  })  : _api = api,
        _store = store ?? SessionStore(),
        _localStore = localStore ?? LocalCourseStore(),
        _cacheStore = cacheStore ?? TimetableCacheStore();

  static final CourseRepository instance = CourseRepository();

  /// 课表缓存多久算过期：过期后启动时才会在后台静默刷新（手动同步不受限制）。
  static const Duration autoSyncInterval = Duration(hours: 12);

  NtuApi? _api;

  /// 当前会话注入给 [NtuApi] 的传输层。
  ///
  /// 纯 HTTP 会话时为 null（transport 由 NtuApi 内部创建并持有）；
  /// 走 WebView 桥接时为 `NtuBridgeTransport`，需要显式 close 才会销毁隐藏 WebView。
  NtuTransport? _transport;

  final SessionStore _store;
  final LocalCourseStore _localStore;
  final TimetableCacheStore _cacheStore;

  List<CourseBlock> _remoteCourses = const [];
  LocalCourseState _local = const LocalCourseState();

  /// 同步课在哪些周被「调走」了（课程 id -> 周次集合）。
  ///
  /// 只用于显示层：`courses` 拿它生成「少了几周」的副本，原始 [_remoteCourses]
  /// 不动，所以重新同步后调课记录仍然生效。持久化在 [LocalCourseState.weeklySkips]。
  Map<String, Set<int>> _weeklySkips = <String, Set<int>>{};

  NtuStudentInfo? _student;

  /// 课表缓存 / 上次同步成功的时刻（本地时间）。
  ///
  /// 只在两处写：同步成功、启动时从 [TimetableCacheStore] 恢复；用来判断缓存是否
  /// 超过 [autoSyncInterval] 需要后台刷新，也给「我的」页显示上次同步时间。
  DateTime? _cacheTime;

  /// 最近一次同步是否因登录过期失败（UI 用来提示重新登录）。
  ///
  /// 登录过期时不静默、也不清课表缓存：课表页展示「登录已过期」横幅，用户仍能
  /// 看到上次同步的课；重新登录并同步成功后由 [sync] 自动清掉这个标记。
  bool _sessionExpired = false;

  /// 后台静默刷新是否正在进行：避免启动刷新和用户手动同步叠在一起。
  bool _autoSyncing = false;

  /// 成绩 / 考试的内存缓存（不持久化）。
  ///
  /// 「学习」Tab 在两个分段之间切来切去时不该反复打教务处；`force = true`
  /// （下拉刷新）时重新请求。解绑 / 换绑 / 登录过期时由 [clearStudyCache]
  /// 一起清掉，避免换账号后看到上一个人的成绩。
  List<NtuGradeItem>? _grades;
  List<NtuExamItem>? _exams;

  String baseUrl = 'https://tdjw.ntu.edu.cn';
  String xnm = '2026';
  String xqm = '3';

  /// 当前学期总周数：统一取「学期设置」，不再写死 19。
  ///
  /// 两边各存一份会脱节：用户把总周数改成 25 后，如果同步课表仍按 19 周解析
  /// zcd，第 20-25 周的课就会被裁掉；改成 12 又会把不存在的周写进周次掩码。
  int get totalWeeks => ScheduleSettings.instance.semester.totalWeeks;

  /// 合并后的课表（远端 - 本周跳过的周 - 隐藏 + 手工）
  List<CourseBlock> get courses {
    final merged = <CourseBlock>[
      // 远端课先按「本周调课」生成调整后的副本，再按 hiddenIds 过滤
      ..._adjustedRemoteCourses()
          .where((c) => !_local.hiddenIds.contains(c.id)),
      ..._local.custom,
    ];
    return List.unmodifiable(merged);
  }

  /// 远端课按 [_weeklySkips] 生成「少了几周」的副本；原始 [_remoteCourses] 不动。
  ///
  /// 被跳过的周直接从 [CourseBlock.weekMask] 里摘掉（没有掩码时按单双周还原成
  /// 整学期掩码），这样课表、搜索、写日历看到的都是「调整后」的课表；
  /// 一周都不剩时不再输出，避免出现 0 周的幽灵块。
  List<CourseBlock> _adjustedRemoteCourses() {
    final result = <CourseBlock>[];
    for (final course in _remoteCourses) {
      final skip = _weeklySkips[course.id];
      if (skip == null || skip.isEmpty) {
        result.add(course);
        continue;
      }
      final mask = _weekMaskWithout(course, skip);
      if (mask == 0) continue;
      result.add(course.copyWith(weekMask: mask));
    }
    return result;
  }

  /// 原课的周次掩码去掉 [skip] 里的周。
  ///
  /// 没有掩码时按 [CourseBlock.parity] 还原成掩码再摘：单双周课不能当成
  /// 「整学期都上、只少一周」（否则被跳过的单周课会跑到双周去）。
  int _weekMaskWithout(CourseBlock course, Set<int> skip) {
    var mask = course.weekMask ?? _parityWeekMask(course.parity, totalWeeks);
    for (final week in skip) {
      // 位掩码只支持 1..62；周次上限（30）之外的脏数据直接忽略
      if (week < 1 || week > 62) continue;
      mask &= ~(1 << (week - 1));
    }
    return mask;
  }

  /// 单双周 → 整学期位掩码（[WeekParity.every] 就是每周都上）
  int _parityWeekMask(WeekParity parity, int weeks) {
    var mask = 0;
    for (var week = 1; week <= weeks; week++) {
      if (parity == WeekParity.odd && week.isEven) continue;
      if (parity == WeekParity.even && week.isOdd) continue;
      mask |= 1 << (week - 1);
    }
    return mask;
  }

  /// 用户手工添加的课
  List<CourseBlock> get customCourses => List.unmodifiable(_local.custom);

  Set<String> get hiddenIds => Set.unmodifiable(_local.hiddenIds);

  /// 课表改过但系统日历还没更新
  bool get calendarDirty => _local.calendarDirty;

  /// 当前本机手工数据的 JSON（给备份用；不含远端课表、会话、学生信息）。
  Map<String, dynamic> exportLocalBackup() => _local.toJson();

  /// 从备份 JSON 覆盖式恢复本机手工数据（custom / hiddenIds / weeklySkips）。
  ///
  /// 只动本机数据：远端课表、登录会话、学生信息、成绩缓存都不受影响；
  /// 导入后标记 [calendarDirty] 为 true（课表变了，系统日历要重新写）。
  /// JSON 顶层结构不对时抛 [ArgumentError]。
  Future<void> importLocalBackup(Map<String, dynamic> json) async {
    final LocalCourseState imported;
    try {
      imported = LocalCourseState.fromJson(json);
    } catch (_) {
      throw ArgumentError('备份里的本机手工数据格式不正确');
    }
    // 拷贝一份，避免仓库后续的增删误改到备份解析结果里的集合
    final skips = <String, Set<int>>{};
    imported.weeklySkips.forEach((id, weeks) {
      skips[id] = <int>{...weeks};
    });
    _local = imported.copyWith(calendarDirty: true);
    _weeklySkips = skips;
    await _localStore.save(_local);
    notifyListeners();
  }

  NtuStudentInfo? get student => _student;

  /// 上次同步成功的时间（= 课表缓存写入时间）；从没同步过时为 null。
  DateTime? get lastSyncAt => _cacheTime;

  /// 最近一次同步是否因登录过期失败（UI 用来提示重新登录）。
  bool get sessionExpired => _sessionExpired;

  /// 课表缓存时间（没同步过为 null）；和 [lastSyncAt] 同义，语义更直白。
  DateTime? get cacheTime => _cacheTime;

  /// 课表缓存是否过期（没缓存或超过 [autoSyncInterval]）。
  bool get cacheStale {
    final time = _cacheTime;
    if (time == null) return true;
    return DateTime.now().difference(time) > autoSyncInterval;
  }

  /// 内存里是否有可显示的同步课表（启动时能先看到上次同步的课）。
  bool get hasCachedTimetable => _remoteCourses.isNotEmpty;

  /// 是否已持有教务系统会话（= 能发查询请求）。
  bool get isBound => _api != null;

  bool isCustomCourse(CourseBlock course) =>
      course.id.startsWith('custom_');

  /// 用 WebView 登录后拿到的 Cookie 绑定，并立刻同步一次，成功才落盘。
  ///
  /// 同步策略见 [_syncWithBridgeFallback]：先走 Dart http；真机上被 WAF 拦
  /// （实测 HTTP 901、body 为空）时自动改走 WebView 桥接，成功后后续的
  /// sync / 空教室查询都会复用这个桥接传输层。
  Future<SyncResult> bindWithCookie(String cookie) async {
    final trimmed = cookie.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Cookie 不能为空');
    }
    // 换绑可能是换账号：旧账号的成绩 / 考试缓存必须先作废。
    clearStudyCache();
    // 换绑前先释放旧会话（可能还开着一个隐藏 WebView）。
    await _releaseApi();
    final SyncResult result;
    try {
      result = await _syncWithBridgeFallback(trimmed);
    } catch (error) {
      // 重新绑定仍然报登录过期（例如刚输入的账号也被踢下线）：保留过期标记，
      // 让 UI 继续引导重新登录，别退回「看不懂的网络错误」。
      if (error is NtuAuthExpiredException) {
        _markSessionExpired();
      }
      await _releaseApi();
      notifyListeners();
      rethrow;
    }
    // 重新绑定并同步成功：登录态已恢复，清掉过期标记（sync 内已清，这里兜底）。
    _clearSessionExpired();
    await _store.save(
      SessionSnapshot(cookie: trimmed, xnm: xnm, xqm: xqm),
    );
    return result;
  }

  /// 启动时恢复：先读本机数据（手工课 + 上次同步的课表缓存），**全程不发网络请求**；
  /// 再安装登录会话，最后把刷新丢到后台。
  ///
  /// 三段式（启动不等网络）：
  /// 1. 手工课 / 隐藏 / 本周调课 + 课表缓存：有缓存就立刻显示上次的课表；
  /// 2. 会话恢复：只创建 [NtuApi] 和传输层（[_installWithoutSync]），不拉课表；
  /// 3. [autoSyncIfStale]：缓存过期才在后台静默刷新，异常全部内部吞掉。
  ///
  /// 真机上会话优先用 WebView 桥接（只有它绕得开 WAF）；桥接创建失败时退回 Dart http。
  /// 冷启动时 WebView 里没有会话级 Cookie，桥接可能看不到登录态——所以这里不拿
  /// 「有没有登录」当结论，真正的判定留到后台刷新（[_confirmAuthExpiredInBackground]）。
  Future<void> restoreFromStore() async {
    // 1. 本机数据：手工数据（custom / hiddenIds / weeklySkips）+ 上次同步的课表缓存
    await _restoreLocalState();
    await _restoreTimetableCache();
    notifyListeners();

    // 2. 恢复登录会话：只安装 api / 传输层，不联网、不拉课表
    if (_api != null) return;
    final snapshot = await _store.load();
    if (snapshot == null || _api != null) return;
    if (snapshot.xnm != null) xnm = snapshot.xnm!;
    if (snapshot.xqm != null) xqm = snapshot.xqm!;

    if (!kIsWeb) {
      try {
        await _installWithoutSync(
          snapshot.cookie,
          NtuBridgeTransport(
            startUrl: _bridgeStartUrl,
            // 会话级 Cookie 冷启动已不在 WebView 里，先把快照里的种回去
            cookie: snapshot.cookie,
          ),
        );
      } catch (_) {
        // 桥接创建失败（平台不支持 / WebView 异常）：退回 Dart http 再装一次
        await _releaseApi();
      }
    }
    if (_api == null) {
      try {
        await _installWithoutSync(snapshot.cookie, null);
      } catch (_) {
        // 会话装不上就当未绑定：缓存还在，「课表」页照常显示上次的课
        await _releaseApi();
      }
    }

    // 3. 后台静默刷新：不 await，过期 / 断网 / 登录失效都不影响已经显示的缓存。
    //    autoSyncIfStale 内部已经 catch 掉所有异常，不会变成全局「未捕获异常」。
    unawaited(autoSyncIfStale());
  }

  /// 读本机手工数据（custom / hiddenIds / weeklySkips），纯本地、不联网。
  Future<void> _restoreLocalState() async {
    _local = await _localStore.load();
    // 拷贝一份，避免仓库内部的增删误改到 store 返回的集合
    final skips = <String, Set<int>>{};
    _local.weeklySkips.forEach((id, weeks) {
      skips[id] = <int>{...weeks};
    });
    _weeklySkips = skips;
  }

  /// 读课表缓存：只恢复课程本身 + 缓存时间 + 学年学期，不发请求。
  ///
  /// 缓存数据走 [courses] 的同一套合并路径，所以「本周调课 / 隐藏 / 手工课」
  /// 恢复后照常生效。
  Future<void> _restoreTimetableCache() async {
    // 已经持有内存课表（例如注入的 api 已经同步过）时不覆盖
    if (_remoteCourses.isNotEmpty) return;
    final cache = await _cacheStore.load();
    if (cache == null) return;
    _remoteCourses = cache.courses;
    _cacheTime = cache.cachedAt;
    // 缓存里带着同步时的学年学期：会话快照缺这两项时也能按对的学期显示
    if (cache.xnm.isNotEmpty) xnm = cache.xnm;
    if (cache.xqm.isNotEmpty) xqm = cache.xqm;
  }

  /// 缓存过期（从没同步过也算过期）时静默刷新一次课表；[force] 时无视缓存时间。
  ///
  /// 只给「启动后台刷新」这类静默路径用：未绑定直接返回，失败不弹错、不打断 UI，
  /// 缓存照常显示；用户手动同步（[sync]）仍会照常抛错、弹提示。
  Future<void> autoSyncIfStale({bool force = false}) async {
    // 没会话 = 没登录：不联网，直接保留缓存（未登录也能看上次同步的课表）
    if (_api == null) return;
    // 上一次后台刷新还没结束：别叠加请求
    if (_autoSyncing) return;

    final cacheTime = _cacheTime;
    if (!force && cacheTime != null) {
      final age = DateTime.now().difference(cacheTime);
      if (age < autoSyncInterval) return;
    }

    _autoSyncing = true;
    try {
      // sync() 成功后会更新 _remoteCourses / _cacheTime、写缓存并 notifyListeners
      await sync();
    } on NtuAuthExpiredException {
      // 登录过期不能静默吞掉：先标记 + 通知，课表页展示「登录已过期」横幅
      //（缓存保留，用户仍能看到上次同步的课），再复核会话是不是真的失效。
      _markSessionExpired();
      try {
        // 登录态可能只是「桥接冷启动看不到 WebView 会话」：先复核，确认失效才清会话
        await _confirmAuthExpiredInBackground();
      } catch (_) {
        // 复核过程本身出错（例如关 WebView 失败）：保留缓存与过期标记，不再额外提示
      }
    } catch (_) {
      // 断网 / WAF / 解析失败：静默吞掉，缓存还在，UI 无需感知
    } finally {
      _autoSyncing = false;
    }
  }

  /// 桥接报「登录过期」时，用同一份 Cookie 走一次 Dart http 复核。
  ///
  /// 冷启动时 WebView 里通常没有会话级 Cookie，桥接可能只看到登录页；但本地快照
  /// 里的 Cookie 仍可能有效。不复核就直接清会话太武断（旧启动流程也是 http 复核后
  /// 才清），所以：
  /// - http 能同步成功 → 会话有效，顺带完成刷新（[_installAndSync] 会写缓存）；
  /// - http 也报登录过期 → 确认失效，清会话（缓存保留）；
  /// - http 其它错误（断网 / WAF 拦截） → 判不了，保留会话快照与缓存，只释放当前实例。
  Future<void> _confirmAuthExpiredInBackground() async {
    final cookie = _api?.cookie;
    // _transport 为 null = 当前就是 Dart http，它的「登录过期」结论直接可信
    if (cookie == null || kIsWeb || _transport == null) {
      await _clearExpiredSession();
      return;
    }
    await _releaseApi();
    try {
      await _installAndSync(cookie, null);
    } on NtuAuthExpiredException {
      // http 也用同一份 Cookie 报过期：确认失效，清会话（缓存保留、过期标记保留）
      _markSessionExpired();
      await _clearExpiredSession();
    } catch (_) {
      await _releaseApi();
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // 会话建立 / 释放（传输层相关的内部实现）
  // ---------------------------------------------------------------------------

  /// 桥接 WebView 的起始页：教务系统首页（同源 fetch 必须从教务系统域发起）。
  String get _bridgeStartUrl =>
      '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/jwglxt/xtgl/index_initMenu.html';

  /// 用指定传输层创建 [NtuApi] 并同步一次。
  ///
  /// 成功：这个 api / transport 成为当前会话（后续 sync、空教室都用它）；
  /// 失败：立刻释放（含隐藏 WebView），异常原样抛给调用方。
  Future<SyncResult> _installAndSync(
    String cookie,
    NtuTransport? transport,
  ) async {
    final api = NtuApi(baseUrl: baseUrl, cookie: cookie, transport: transport);
    _api = api;
    _transport = transport;
    try {
      return await sync();
    } catch (_) {
      await _releaseApi();
      rethrow;
    }
  }

  /// 只安装会话（创建 [NtuApi] 和传输层、保存 Cookie 快照），**不联网**。
  ///
  /// 和 [_installAndSync] 的区别：不调用 [sync]，启动时不用等教务处响应；
  /// 第一次联网交给 [autoSyncIfStale]（缓存过期时）或用户手动同步。
  /// 建 api / 写快照失败时释放已装上的会话，异常原样抛给调用方。
  Future<void> _installWithoutSync(
    String cookie,
    NtuTransport? transport,
  ) async {
    final api = NtuApi(baseUrl: baseUrl, cookie: cookie, transport: transport);
    _api = api;
    _transport = transport;
    try {
      await _store.save(SessionSnapshot(cookie: cookie, xnm: xnm, xqm: xqm));
    } catch (_) {
      await _releaseApi();
      rethrow;
    }
    // 会话装好后立刻通知：「我的」页的登录态要从「未绑定」切到已绑定
    // （课表缓存已经先 notify 过一次，所以缓存照常显示，不受这里影响）。
    notifyListeners();
  }

  /// 绑定策略：先 Dart http；被 WAF 拦住或其它非登录态失败时，再用 WebView 桥接重试一次。
  ///
  /// Web 端没有 WebView（桥接实现会抛 UnsupportedError），所以 `kIsWeb` 时直接
  /// 把 http 的原始错误抛出去，绝不让 Web 预览走到桥接。
  Future<SyncResult> _syncWithBridgeFallback(String cookie) async {
    try {
      return await _installAndSync(cookie, null);
    } catch (error, stack) {
      if (error is NtuAuthExpiredException) {
        _markSessionExpired();
      }
      await _releaseApi();
      if (error is NtuAuthExpiredException || kIsWeb) {
        // 登录态问题换传输层也没用；Web 端没有 WebView 可用。
        Error.throwWithStackTrace(error, stack);
      }
      try {
        return await _installAndSync(
          cookie,
          NtuBridgeTransport(startUrl: _bridgeStartUrl, cookie: cookie),
        );
      } catch (bridgeError, bridgeStack) {
        if (bridgeError is NtuAuthExpiredException) {
          _markSessionExpired();
        }
        await _releaseApi();
        if (bridgeError is UnsupportedError ||
            bridgeError is UnimplementedError) {
          // 平台不支持 WebView 桥接（如 Web 预览 / 没有头实现的目标平台）：
          // 抛原始 http 错误，别把「平台不支持」暴露给用户。
          Error.throwWithStackTrace(error, stack);
        }
        Error.throwWithStackTrace(bridgeError, bridgeStack);
      }
    }
  }

  /// 关闭并丢弃当前会话（api 与它持有的 transport）。
  Future<void> _releaseApi() async {
    final api = _api;
    final transport = _transport;
    _api = null;
    _transport = null;
    // 桥接的隐藏 WebView 释放是异步的：先等它真的销毁，再兜底释放 api
    // （NtuApi.close 会再调一次 transport.close，桥接实现做了幂等保护）。
    if (transport != null) {
      await transport.close();
    }
    api?.close();
  }

  /// 登录态确认失效：清掉本地会话与学生信息，让 UI 回到「未绑定」。
  ///
  /// **不动课表缓存**：缓存里只有课程 / 教师 / 教室，没有学生个人信息；留着还能
  /// 让用户先看上次的课表，下次登录并手动同步会覆盖它（解绑 / 清除本机数据才清）。
  Future<void> _clearExpiredSession() async {
    await _releaseApi();
    await _store.clear();
    _student = null;
    clearStudyCache();
    // 会话虽然清掉了，但课表缓存还是旧的：保留过期标记，课表页继续提示重新登录。
    _sessionExpired = true;
    notifyListeners();
  }

  /// 标记「登录态已过期」并通知 UI；重复调用不重复通知。
  ///
  /// 课表缓存刻意保留（不静默、不清缓存），等 [sync] 成功或重新绑定成功后清标记。
  void _markSessionExpired() {
    if (_sessionExpired) return;
    _sessionExpired = true;
    notifyListeners();
  }

  /// 同步成功 / 重新绑定成功后清除「登录已过期」标记。
  void _clearSessionExpired() {
    if (!_sessionExpired) return;
    _sessionExpired = false;
    notifyListeners();
  }

  /// 拉一次课表（手动同步 / 后台刷新共用）；成功后顺带更新课表缓存。
  ///
  /// 失败时原样抛给调用方：手动同步要弹错误提示，后台刷新由 [autoSyncIfStale] 吞掉。
  /// 登录过期（[NtuAuthExpiredException]）会先置 [sessionExpired] 并通知 UI，
  /// 再照常抛出，由调用方引导重新登录。
  Future<SyncResult> sync() async {
    final api = _api;
    if (api == null) {
      throw NtuApiException('还没有登录，先绑定账号');
    }
    try {
      final response = await api.fetchTimetable(
        xnm: xnm,
        xqm: xqm,
        totalWeeks: totalWeeks,
      );
      _remoteCourses = response.courses;
      // 注意：这里**不**清空 _weeklySkips —— 用户做的本周调课要跨同步保留；
      // 远端 id 变了的旧记录只是不再命中，放着不影响显示（有 1..62 的范围过滤）。
      _student = response.student;
      final syncedAt = DateTime.now();
      _cacheTime = syncedAt;
      // 同步成功 = 登录态有效：顺手清掉过期标记，课表页的过期横幅随之消失。
      _sessionExpired = false;
      notifyListeners();
      // 先通知 UI 再落盘：课表立刻可见，写 SecureStorage 的几毫秒不挡首帧。
      // 落盘失败不影响本次同步（TimetableCacheStore.save 内部已吞异常）。
      await _saveTimetableCache(syncedAt);
      return SyncResult(
        courseCount: courses.length,
        studentName: _student?.name,
      );
    } on NtuAuthExpiredException {
      // 继续抛出（profile / 课表页据此引导登录）；这里只负责把状态告诉 UI。
      _markSessionExpired();
      rethrow;
    }
  }

  /// 把当前同步课表写进本机缓存（只写课程 + 缓存时间 + 学年学期）。
  Future<void> _saveTimetableCache(DateTime cachedAt) async {
    await _cacheStore.save(
      TimetableCache(
        courses: _remoteCourses,
        cachedAt: cachedAt,
        xnm: xnm,
        xqm: xqm,
      ),
    );
  }

  /// 手工添加一节课（补课、自习、调课后的新时间）
  Future<void> addCustomCourse(CourseBlock course) async {
    final id = course.id.startsWith('custom_')
        ? course.id
        : 'custom_${DateTime.now().microsecondsSinceEpoch}';
    final saved = CourseBlock(
      id: id,
      name: course.name,
      teacher: course.teacher,
      room: course.room,
      campus: course.campus,
      day: course.day,
      startSection: course.startSection,
      endSection: course.endSection,
      weekMask: course.weekMask ?? _everyWeekMask(totalWeeks),
      colorIndex: course.colorIndex,
    );
    _local = _local.copyWith(
      custom: [..._local.custom, saved],
      calendarDirty: true,
    );
    await _localStore.save(_local);
    notifyListeners();
  }

  /// 修改手工课程（同样是「课表变了」）
  Future<void> updateCustomCourse(CourseBlock course) async {
    final list = _local.custom.map((c) => c.id == course.id ? course : c).toList();
    _local = _local.copyWith(custom: list, calendarDirty: true);
    await _localStore.save(_local);
    notifyListeners();
  }

  /// 删除一节课：
  /// - 手工课 → 直接删；
  /// - 教务同步来的课 → 只记 id 隐藏（下次同步还在，但课表不显示）
  Future<void> deleteCourse(CourseBlock course) async {
    if (isCustomCourse(course)) {
      final list = _local.custom.where((c) => c.id != course.id).toList();
      _local = _local.copyWith(custom: list, calendarDirty: true);
    } else {
      final hidden = {..._local.hiddenIds, course.id};
      _local = _local.copyWith(hiddenIds: hidden, calendarDirty: true);
    }
    await _localStore.save(_local);
    notifyListeners();
  }

  /// 恢复被隐藏的同步课程
  Future<void> restoreHiddenCourse(String courseId) async {
    final hidden = {..._local.hiddenIds}..remove(courseId);
    _local = _local.copyWith(hiddenIds: hidden, calendarDirty: true);
    await _localStore.save(_local);
    notifyListeners();
  }

  /// 本周调课：把 [course] 挪到 [week] 这一周的 [day] + [startSection]..[endSection]。
  ///
  /// - 手工课：直接改自身（只改星期 / 节次，周次不变）；
  /// - 同步课：该周从原位置消失（写进 [_weeklySkips]），新位置生成一条只上这一周的
  ///   副本；教务数据不动，重新同步后调课记录仍然生效。
  ///
  /// 选中的周本来就不上这门课（等于补课）时不写跳过记录，只建副本。
  /// 返回的 [MoveWeekResult] 交给 [undoMoveWeek] 可以撤销。
  Future<MoveWeekResult> moveCourseThisWeek(
    CourseBlock course, {
    required int week,
    required int day,
    required int startSection,
    required int endSection,
  }) async {
    final total = totalWeeks;
    if (week < 1 || week > total) {
      throw ArgumentError('周次超出范围：$week（应为 1-$total）');
    }
    if (day < 1 || day > 7) {
      throw ArgumentError('星期超出范围：$day（应为 1-7）');
    }
    if (startSection < 1 ||
        endSection > kSectionCount ||
        startSection > endSection) {
      throw ArgumentError('节次超出范围：$startSection-$endSection');
    }

    // 手工课：就是自己的记录，直接改自身，不生成副本、不写跳过
    if (isCustomCourse(course)) {
      await updateCustomCourse(course.copyWith(
        day: day,
        startSection: startSection,
        endSection: endSection,
      ));
      return MoveWeekResult(
        courseId: course.id,
        createdId: null,
        week: week,
        oldDay: course.day,
        oldStartSection: course.startSection,
        oldEndSection: course.endSection,
      );
    }

    // 同步课：原课这一周本来就上的话才需要隐藏；补课场景跳过记录不动
    final skips = <String, Set<int>>{..._weeklySkips};
    if (course.activeIn(week)) {
      skips[course.id] = {...?skips[course.id], week};
    }
    final copyId = 'custom_${DateTime.now().microsecondsSinceEpoch}';
    final copy = CourseBlock(
      id: copyId,
      name: course.name,
      teacher: course.teacher,
      room: course.room,
      campus: course.campus,
      day: day,
      startSection: startSection,
      endSection: endSection,
      // 这条副本只上被调到的这一周
      weekMask: 1 << (week - 1),
      parity: WeekParity.every,
      colorIndex: course.colorIndex,
    );
    _weeklySkips = skips;
    _local = _local.copyWith(
      custom: [..._local.custom, copy],
      weeklySkips: skips,
      calendarDirty: true,
    );
    await _localStore.save(_local);
    notifyListeners();
    return MoveWeekResult(
      courseId: course.id,
      createdId: copyId,
      week: week,
      oldDay: course.day,
      oldStartSection: course.startSection,
      oldEndSection: course.endSection,
    );
  }

  /// 撤销一次本周调课：删掉副本，并让原课的这一周重新显示。
  ///
  /// 手工课是直接改自身的，撤销时把星期 / 节次改回 [MoveWeekResult] 记的原位置。
  Future<void> undoMoveWeek(MoveWeekResult result) async {
    // 1. 删掉副本（手工课直改时 createdId 为 null，走下面的位置还原）
    if (result.createdId != null) {
      final list =
          _local.custom.where((c) => c.id != result.createdId).toList();
      _local = _local.copyWith(custom: list);
    } else {
      final index = _local.custom.indexWhere((c) => c.id == result.courseId);
      if (index != -1) {
        final list = [..._local.custom];
        list[index] = list[index].copyWith(
          day: result.oldDay,
          startSection: result.oldStartSection,
          endSection: result.oldEndSection,
        );
        _local = _local.copyWith(custom: list);
      }
    }

    // 2. 原课的这一周从跳过记录里移除
    final skips = <String, Set<int>>{..._weeklySkips};
    final remaining = <int>{...?skips[result.courseId]}..remove(result.week);
    if (remaining.isEmpty) {
      skips.remove(result.courseId);
    } else {
      skips[result.courseId] = remaining;
    }
    _weeklySkips = skips;
    _local = _local.copyWith(weeklySkips: skips, calendarDirty: true);
    await _localStore.save(_local);
    notifyListeners();
  }

  /// 日历写完一次后调用
  Future<void> markCalendarSynced() async {
    _local = _local.copyWith(calendarDirty: false);
    await _localStore.save(_local);
    notifyListeners();
  }

  int _everyWeekMask(int weeks) {
    var mask = 0;
    for (var w = 1; w <= weeks; w++) {
      mask |= 1 << (w - 1);
    }
    return mask;
  }

  /// 查空教室（需要已登录）
  Future<List<NtuEmptyRoomItem>> emptyRooms({
    required int week,
    required int weekday,
    required int section,
    required String campusId,
    String buildingId = '',
    String roomTypeId = '',
  }) {
    final api = _api;
    if (api == null) {
      throw NtuApiException('还没有登录，先登录教务系统');
    }
    return api.fetchEmptyRooms(
      xnm: xnm,
      xqm: xqm,
      xqhId: campusId,
      week: week,
      weekday: weekday,
      section: section,
      buildingId: buildingId,
      roomTypeId: roomTypeId,
    );
  }

  /// 查成绩（需要已登录）。
  ///
  /// 默认走内存缓存：切换「成绩 / 考试」分段、进出页面都不重复请求；
  /// [force] 为 true 时（下拉刷新）重新拉一次并覆盖缓存。
  Future<List<NtuGradeItem>> fetchGrades({bool force = false}) async {
    final cached = _grades;
    if (!force && cached != null) return cached;

    final api = _api;
    if (api == null) {
      throw NtuApiException('还没有登录，先绑定账号');
    }
    final grades = await api.fetchGrades(xnm: xnm, xqm: xqm);
    _grades = grades;
    return grades;
  }

  /// 查考试安排（需要已登录，缓存策略同 [fetchGrades]）。
  Future<List<NtuExamItem>> fetchExams({bool force = false}) async {
    final cached = _exams;
    if (!force && cached != null) return cached;

    final api = _api;
    if (api == null) {
      throw NtuApiException('还没有登录，先绑定账号');
    }
    final exams = await api.fetchExams(xnm: xnm, xqm: xqm);
    _exams = exams;
    return exams;
  }

  /// 清掉成绩 / 考试的轻量缓存（纯内存操作，不联网、不通知监听者）。
  void clearStudyCache() {
    _grades = null;
    _exams = null;
  }

  /// 解除绑定：清会话、远端课表与课表缓存；手工课表（含本周调课记录）保留
  Future<void> unbind() async {
    // 桥接模式要把隐藏 WebView 一起关掉，否则它会一直占着 WebView 实例。
    await _releaseApi();
    _remoteCourses = const [];
    // 和 custom 一样保留 _weeklySkips：手工副本还在，重新登录后原课该藏还得藏
    _student = null;
    _cacheTime = null;
    // 用户主动解绑：不再提示「登录已过期」，回到未绑定状态由「去登录」引导。
    _sessionExpired = false;
    clearStudyCache();
    // 解绑即清课表缓存：不留上一个账号的课表在本机
    await _cacheStore.clear();
    await _store.clear();
    notifyListeners();
  }

  /// 清掉本机课表缓存与内存里的同步课表（「关于 → 清除本机全部数据」用）。
  ///
  /// 只清缓存，不动登录会话与手工课；要连会话一起清时用 [unbind]。
  Future<void> clearTimetableCache() async {
    await _cacheStore.clear();
    _remoteCourses = const [];
    _cacheTime = null;
    notifyListeners();
  }

  /// 拿某一周的课（单双周 / 周次范围已由 CourseBlock.activeIn 处理）
  List<CourseBlock> coursesOfWeek(int week) =>
      courses.where((c) => c.activeIn(week)).toList();

  @override
  void dispose() {
    // dispose 是同步的：关闭动作发出去即可，桥接的 close 内部做了幂等与异常兜底。
    _transport?.close();
    _api?.close();
    _api = null;
    _transport = null;
    super.dispose();
  }
}
