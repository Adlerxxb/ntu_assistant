// WebView 桥接传输层：把「发 HTTP 请求」这件事交给内嵌 WebView 里的 JS fetch。
//
// 为什么要这样做：学校 WAF 会拦截 Dart http 客户端（真实表现：HTTP 901、body 为空；
// 补 `User-Agent` / `Referer` / `Origin` 仍然 901），但对「真浏览器发出来的请求」放行。
// 于是真机上用一个**不可见**的 HeadlessInAppWebView 打开教务系统首页（此时 WebView 的
// Cookie 存储里有登录后的 JSESSIONID），再在页面里用 `fetch(..., credentials:'include')`
// 调接口——请求天然带真实浏览器指纹、真实 Cookie、正确的 Referer/Origin，从而绕开 WAF。
//
// 工作方式：
// 1. 懒启动：第一次 [post] 时才 `run()` 隐藏 WebView，加载 [startUrl]，等 `onLoadStop`；
// 2. `onWebViewCreated` 里注册 JS 回调 `ntuFetch`；
// 3. 每次请求生成自增 id，JS 侧 fetch 结束后把 `(id, status, text)` 回传，
//    Dart 侧用 `Map<int, Completer<NtuHttpResult>>` 找到对应请求并完成它；
// 4. 单次请求 20 秒超时；[close] 释放隐藏 WebView 并让所有挂起请求立刻失败。
//
// 说明：业务响应（权限 / 登录页 HTML / JSON 结构）仍然原样交给 `NtuApi` 统一
// 处理，保证和 Dart http 实现的行为一致；这里只多做一件事——页面被 SSO 重定向
// 到非教务系统域时，把随后必然发生的跨域 `Failed to fetch` 识别成
// [NtuAuthExpiredException]，避免 UI 把它当成看不懂的网络错误。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'ntu_transport.dart';

/// JS 侧调用 Dart 的回调名，两边必须一致。
const String _kHandlerName = 'ntuFetch';

/// 整个桥接传输层：一个不可见 WebView + 一串 JS fetch。
class NtuBridgeTransport implements NtuTransport {
  NtuBridgeTransport({required this.startUrl, this.cookie = ''});

  /// 桥接 WebView 打开的起始页（教务系统主页；同源 fetch 必须从教务系统域发起）。
  final String startUrl;

  /// 上次登录拿到的 Cookie（`JSESSIONID=...; route=...`）。
  ///
  /// `JSESSIONID` 是**会话级** Cookie：App 进程被杀后 WebView 里就没了，
  /// 所以冷启动恢复会话时必须先用它给 WebView 播种，否则桥接只能看到登录页。
  final String cookie;

  /// 登录页加载超时：超时说明 WebView / 网络有问题，直接报错而不是干等。
  static const Duration _loadTimeout = Duration(seconds: 20);

  /// 单次接口请求超时。
  static const Duration _requestTimeout = Duration(seconds: 20);

  /// 隐藏 WebView 本体（只在第一次 post 时才创建）。
  HeadlessInAppWebView? _headless;

  /// WebView 页面控制器（注册 JS 回调 / 执行 JS 都靠它）。
  InAppWebViewController? _controller;

  /// 最近一次 `onLoadStop` 落到的最终 URL。
  ///
  /// 登录态有效时应该还在教务系统域；被 SSO 重定向后会变成统一身份认证
  /// （authserver / ehall 等）的域，此时页面里 fetch 教务系统接口就是跨域请求，
  /// 必然被 CORS 拦成 `Failed to fetch` —— 这是「登录过期」的可观测信号。
  /// 加载过程中可能还没记录（null），此时不判过期，交给后续超时 / JS 错误路径。
  Uri? _landedUri;

  /// 「页面加载完成」信号；[close] 会提前唤醒它，避免启动流程一直挂着。
  Completer<void>? _ready;

  /// 启动流程去重：并发 post 只启动一次。
  Future<void>? _startFuture;

  bool _closed = false;

  /// 自增请求 id（JS 回传时用来配对）。
  int _nextId = 0;

  /// 还没拿到结果的请求。
  final Map<int, Completer<NtuHttpResult>> _pending =
      <int, Completer<NtuHttpResult>>{};

  /// 桥接页面是否还在教务系统域（被 SSO 重定向后会变成 authserver/ehall 等域）。
  ///
  /// 只在已经记录到落点、且主机名明确不匹配时才判过期：`onLoadStop` 可能比
  /// 本次 fetch 晚到，加载中途不能凭「还没记录」就误判成登录过期。
  bool get _isOnExpectedOrigin {
    final landed = _landedUri;
    if (landed == null) return true; // 还没加载完，交给后续超时
    final expected = Uri.parse(startUrl);
    return landed.host == expected.host;
  }

  @override
  Future<NtuHttpResult> post(
    String path, {
    Map<String, String> query = const <String, String>{},
    Map<String, String> form = const <String, String>{},
  }) async {
    await _ensureStarted();
    if (_closed) {
      throw const NtuApiException('WebView 桥接已关闭');
    }
    // 首页被 302 到统一身份认证：页面已经不在教务系统域，从这里 fetch 必然
    // 跨域失败。先判掉，UI 才能把「登录过期」和真正的网络错误区分开。
    if (!_isOnExpectedOrigin) {
      throw const NtuAuthExpiredException('教务系统登录已过期，请重新登录');
    }
    final controller = _controller;
    if (controller == null) {
      throw const NtuApiException('WebView 尚未就绪');
    }

    final id = _nextId;
    _nextId += 1;
    final completer = Completer<NtuHttpResult>();
    _pending[id] = completer;

    // 先建 timeout future：close() 或平台异常可能在下面的 await 间隙里完成
    // 这个 completer，提前建好，「结果」和「超时」两条路径都有人接。
    final resultFuture = completer.future.timeout(_requestTimeout);
    // 但它在 evaluateJavascript 期间还没人 await；如果这时 close() 把 completer
    // 报错，这个 future 会以「未处理异步异常」的形式冒到 zone 里（Flutter 会打成
    // 红字）。ignore() 只是声明「别把它算成未处理」，真正错误仍由下面的 await 抛。
    resultFuture.ignore();

    final source = _buildFetchScript(
      id: id,
      url: _resolveUrl(path, query),
      form: form,
    );
    try {
      // 返回值不用：真正的结果从 JS 回调（_handleJsResult）里拿。
      await controller.evaluateJavascript(source: source);
    } catch (error) {
      _pending.remove(id);
      if (!completer.isCompleted) {
        completer.completeError(NtuApiException('WebView 执行脚本失败：$error'));
      }
    }

    NtuHttpResult result;
    try {
      result = await resultFuture;
    } on TimeoutException {
      _pending.remove(id);
      throw NtuApiException('请求超时（${_requestTimeout.inSeconds} 秒）：$path');
    }

    // 0 = JS 里 fetch 直接抛异常（网络断了 / 被拦截 / 跨域等）。
    if (result.statusCode == 0 || result.text.startsWith('JSERR:')) {
      // 页面被重定向到统一身份认证后，在登录页里 fetch 教务系统域会因跨域失败
      // （`JSERR:Failed to fetch`）。这种失败本质是登录过期，不是网络故障。
      if (!_isOnExpectedOrigin) {
        throw const NtuAuthExpiredException('教务系统登录已过期，请重新登录');
      }
      throw NtuApiException('WebView 请求失败：${_snippet(result.text)}');
    }
    return result;
  }

  @override
  Future<void> close() async {
    if (_closed) return; // 幂等：解绑 / dispose / 换绑可能重复调用
    _closed = true;
    _startFuture = null;

    // 唤醒等待页面加载的启动流程：用 complete（而不是 completeError）是刻意的，
    // 那边 await 之后紧接着检查 _closed 会抛「已关闭」，不会产生未捕获异步异常。
    final ready = _ready;
    _ready = null;
    if (ready != null && !ready.isCompleted) {
      ready.complete();
    }

    // 所有挂起请求立刻失败，别让调用方等满 20 秒超时。
    final pending = List<Completer<NtuHttpResult>>.of(_pending.values);
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(const NtuApiException('WebView 桥接已关闭'));
      }
    }

    await _disposeWebView();
  }

  // ---------------------------------------------------------------------------
  // 启动流程
  // ---------------------------------------------------------------------------

  /// 懒启动：并发调用只真正启动一次；失败后允许下次重试。
  Future<void> _ensureStarted() async {
    if (_closed) {
      throw const NtuApiException('WebView 桥接已关闭');
    }
    final started = _startFuture;
    if (started != null) {
      await started;
      return;
    }
    final future = _startInternal();
    _startFuture = future;
    try {
      await future;
    } catch (_) {
      if (identical(_startFuture, future)) {
        _startFuture = null;
      }
      rethrow;
    }
  }

  Future<void> _startInternal() async {
    if (_closed) {
      throw const NtuApiException('WebView 桥接已关闭');
    }
    final ready = Completer<void>();
    _ready = ready;
    // 新一轮启动：上一个页面的落点作废，等本次 onLoadStop 重新记录。
    _landedUri = null;

    // 只用最保守的构造参数子集：initialUrlRequest + initialSettings +
    // onWebViewCreated + onLoadStop（这些在 flutter_inappwebview 6.x 的
    // HeadlessInAppWebView 上都有，且与 InAppWebView 同名同义）。
    final headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(startUrl)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        // Android：让 WebView 接受第三方（SSO 域）写入的 Cookie；
        // iOS：允许与 App 内其它 WKWebView 共享 Cookie 存储。
        thirdPartyCookiesEnabled: true,
        sharedCookiesEnabled: true,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
        controller.addJavaScriptHandler(
          handlerName: _kHandlerName,
          callback: _handleJsResult,
        );
      },
      onLoadStop: (controller, url) {
        // 记录最终落点：被 SSO 重定向后 host 会变，用来识别登录过期。
        // 重定向链上 onLoadStop 可能触发多次，每次都以最后一次为准；
        // 解析不出 host 的页面（如 about:blank）不覆盖，避免误判。
        final raw = url?.toString();
        if (raw != null && raw.isNotEmpty) {
          final landed = Uri.tryParse(raw);
          if (landed != null && landed.host.isNotEmpty) {
            _landedUri = landed;
          }
        }
        if (!ready.isCompleted) {
          ready.complete();
        }
      },
    );
    _headless = headless;

    // 先把本地保存的会话 Cookie 写进 WebView 的 Cookie 存储，再加载页面。
    await _seedCookies();

    try {
      // run() 返回 Future<void>：Android 侧把隐藏 WebView 挂到 Activity 上（不可见）。
      await headless.run();
    } catch (error) {
      await _disposeWebView();
      throw NtuApiException('WebView 启动失败：$error');
    }

    try {
      await ready.future.timeout(_loadTimeout);
    } on TimeoutException {
      await _disposeWebView();
      throw const NtuApiException('登录页加载超时');
    }

    if (_closed) {
      throw const NtuApiException('WebView 桥接已关闭');
    }
    if (_controller == null) {
      await _disposeWebView();
      throw const NtuApiException('WebView 初始化失败：没有拿到页面控制器');
    }
  }

  /// 把 [cookie] 拆成单个 Cookie 写进 WebView 的 Cookie 存储。
  ///
  /// 失败不阻塞启动：WebView 里可能本来就有有效会话（比如刚登录完）。
  Future<void> _seedCookies() async {
    final raw = cookie.trim();
    if (raw.isEmpty) return;
    try {
      final manager = await CookieManager.instance();
      final parsed = Uri.parse(startUrl);
      final url = WebUri('${parsed.scheme}://${parsed.host}/jwglxt/');
      for (final part in raw.split(';')) {
        final index = part.indexOf('=');
        if (index <= 0) continue;
        final name = part.substring(0, index).trim();
        final value = part.substring(index + 1).trim();
        if (name.isEmpty || value.isEmpty) continue;
        await manager.setCookie(
          url: url,
          name: name,
          value: value,
          path: '/jwglxt',
          isHttpOnly: true,
        );
      }
    } catch (_) {
      // 写 Cookie 失败就靠 WebView 自带的会话
    }
  }

  /// 释放当前这一轮启动的隐藏 WebView（幂等）。
  Future<void> _disposeWebView() async {
    final headless = _headless;
    _headless = null;
    _controller = null;
    if (headless == null) return;
    try {
      await headless.dispose();
    } catch (_) {
      // 平台侧可能已经销毁过；close() 语义要求幂等，这里忽略。
    }
  }

  // ---------------------------------------------------------------------------
  // JS 回调 / 脚本拼接
  // ---------------------------------------------------------------------------

  /// JS 侧 `callHandler('ntuFetch', id, status, text)` 的 Dart 端。
  void _handleJsResult(List<dynamic> arguments) {
    if (arguments.length < 3) return;
    final id = _asInt(arguments[0]);
    if (id == null) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    final status = _asInt(arguments[1]) ?? 0;
    final text = arguments[2] == null ? '' : arguments[2].toString();
    completer.complete(NtuHttpResult(status, text));
  }

  /// 把 path + query 拼成完整 URL。
  ///
  /// 用 [Uri] 拼（而不是字符串加法）保证 query 里的中文 / 特殊字符被正确编码。
  String _resolveUrl(String path, Map<String, String> query) {
    final uri = Uri.parse('$_origin$path');
    if (query.isEmpty && !uri.hasQuery) {
      return uri.toString();
    }
    // path 自带 query 时先解码再合并，避免把 `?` 丢掉。
    final merged = <String, String>{
      ...uri.queryParameters,
      ...query,
    };
    return uri.replace(queryParameters: merged).toString();
  }

  /// 起始页的 origin（`scheme://host[:port]`）；解析不出来时退回去掉末尾 `/` 的 startUrl。
  String get _origin {
    final uri = Uri.tryParse(startUrl);
    if (uri == null || uri.scheme.isEmpty || uri.host.isEmpty) {
      return startUrl.replaceFirst(RegExp(r'/+$'), '');
    }
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port';
  }

  /// 拼出 JS：URL / 表单 / id 全部走 [jsonEncode]，避免中文、引号、反斜杠把脚本弄坏。
  String _buildFetchScript({
    required int id,
    required String url,
    required Map<String, String> form,
  }) {
    final idJson = jsonEncode(id);
    final urlJson = jsonEncode(url);
    final formJson = jsonEncode(form);
    return '''
(function () {
  var id = $idJson;
  var url = $urlJson;
  var form = $formJson;
  (async function () {
    try {
      var body = new URLSearchParams(form).toString();
      var r = await fetch(url, {
        method: 'POST',
        credentials: 'include',
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
          'X-Requested-With': 'XMLHttpRequest'
        },
        body: body
      });
      var t = await r.text();
      window.flutter_inappwebview.callHandler('$_kHandlerName', id, r.status, t);
    } catch (e) {
      window.flutter_inappwebview.callHandler(
        '$_kHandlerName', id, 0,
        'JSERR:' + (e && e.message ? e.message : e)
      );
    }
  })();
})();
''';
  }
}

/// JS 回传的 id / status 可能是 int、num 或字符串，统一转 int。
int? _asInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString().trim());
}

/// 响应前 200 字符（压平换行，方便塞进异常 message）。
String _snippet(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.length <= 200) return flat;
  return '${flat.substring(0, 200)}…';
}
