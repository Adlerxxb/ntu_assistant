// 教务系统「传输层」：把「请求怎么发出去」和「响应怎么解释」拆开。
//
// 为什么需要这一层：学校 WAF 会拦截 Dart http 客户端（默认 UA 是
// `Dart/3.x (dart:io)`），实测返回非标准的 **HTTP 901 + 空 body**；补
// `User-Agent` / `Referer` / `Origin` 之后依然 901。唯一稳定的办法是让请求从
// 真正的 WebView 里用 `fetch` 发出（真实浏览器指纹 + WebView 里的真实 Cookie），
// 也就是 `bridge_transport_io.dart` 里的 NtuBridgeTransport。
//
// 本文件提供：
// 1. [NtuTransport]：传输层接口，`NtuApi` 只依赖它；
// 2. [NtuHttpTransport]：原来的 Dart http 实现（原样搬过来），作为兜底——
//    非移动端（Web / 桌面）、以及 WAF 放行的网络环境仍然走它；
// 3. 异常类：[NtuApiException] 及其子类。
//
// 依赖方向：`ntu_api.dart` → `ntu_transport.dart` → (http)。
// 异常类放在这里（而不是 ntu_api.dart）是为了让桥接传输层也能抛同一组异常，
// 同时避免 `ntu_api.dart` 与 `bridge_transport*.dart` 互相 import 形成环。
// `ntu_api.dart` 会 re-export 这组异常类，调用方的 import 不用改。

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// 伪装成手机 Chrome 的 UA：学校网关会拦截 `Dart/3.x (dart:io)`，
/// 实测被拦时返回非标准 HTTP 901（body 为空）。
const String _kBrowserUserAgent =
    'Mozilla/5.0 (Linux; Android 15; 2605EPN8EC) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

/// 一次 POST 的结果：状态码 + 已经按 UTF-8 解码好的响应体。
class NtuHttpResult {
  const NtuHttpResult(this.statusCode, this.text);

  /// HTTP 状态码。桥接实现里 `0` 表示「JS 里 fetch 直接抛异常」。
  final int statusCode;

  /// 响应体（UTF-8 文本）；可能为空串（WAF 拦截时就是空 body）。
  final String text;
}

/// 教务系统查询接口的传输层抽象。
///
/// 两个实现：
/// - [NtuHttpTransport]：Dart http，Web / 桌面 / 兜底用；
/// - `NtuBridgeTransport`（条件导入）：真机上 WebView 内 JS fetch，绕 WAF。
///
/// 约定：[post] **只负责发出请求并拿回状态码和文本**，不做登录态 / 权限判断
/// （那是 `NtuApi` 的职责，桥接实现也拿不到那些语义）。网络层失败、超时、
/// 响应不是合法 UTF-8 时统一抛 [NtuApiException] 或其子类。
abstract class NtuTransport {
  /// path 形如 `/jwglxt/kbcx/xskbcx_cxXsgrkb.html`（以 `/` 开头、不含域名）。
  ///
  /// [query] 会拼到 URL 上，[form] 会编码成
  /// `application/x-www-form-urlencoded` 的请求体。
  Future<NtuHttpResult> post(
    String path, {
    Map<String, String> query = const <String, String>{},
    Map<String, String> form = const <String, String>{},
  });

  /// 释放底层资源（HTTP 连接池 / 隐藏 WebView）。
  ///
  /// **必须幂等**：解绑、dispose、换绑都可能重复调用它。
  Future<void> close();
}

/// 纯 Dart http 实现：保留改造前的全部行为（伪装 UA、15 秒超时、强制 UTF-8）。
///
/// 保留它的意义：Web 端没有可用的 WebView 桥接，只能走 HTTP；桌面端、
/// 以及 WAF 没有拦截的网络环境下也优先用它（省一次 WebView 启动开销）。
class NtuHttpTransport implements NtuTransport {
  NtuHttpTransport({
    required this.baseUrl,
    required this.cookie,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// 例：`https://tdjw.ntu.edu.cn`（末尾带不带 `/` 都可以）
  final String baseUrl;

  /// WebView 登录后从 CookieManager 取出的完整 Cookie 串，如 `JSESSIONID=xxxx`
  final String cookie;

  final http.Client _client;

  /// 所有请求统一 15 秒超时。
  static const Duration _timeout = Duration(seconds: 15);

  @override
  Future<NtuHttpResult> post(
    String path, {
    Map<String, String> query = const <String, String>{},
    Map<String, String> form = const <String, String>{},
  }) async {
    // 空 Cookie 等价于没登录：快速失败，别等网络往返、也别去碰 WAF。
    // 这个判断放在 HTTP 传输层，而不是 `NtuApi._post` 里：桥接传输层用的是
    // WebView 自己的 Cookie 存储，上层传进来的 cookie 字符串它根本不用，
    // 放在公共层会把「WebView 已登录但 cookie 串为空」误判成登录过期。
    if (cookie.trim().isEmpty) {
      throw const NtuAuthExpiredException('登录 Cookie 为空，请重新登录');
    }
    final uri = _buildUri(path, query);
    // 学校的网关/WAF 会拦截默认的 `Dart/3.x (dart:io)` UA，直接返回非标准状态码
    // （实测返回 HTTP 901，body 为空）。这里伪装成手机 Chrome 的请求头。
    final origin = _origin;
    http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'Content-Type':
                  'application/x-www-form-urlencoded; charset=UTF-8',
              'X-Requested-With': 'XMLHttpRequest',
              'Accept': 'application/json, text/javascript, */*; q=0.01',
              'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
              'Origin': origin,
              'Referer': '$origin/jwglxt/xtgl/index_initMenu.html',
              'User-Agent': _kBrowserUserAgent,
              'Cookie': cookie,
            },
            body: _encodeForm(form),
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw NtuApiException('请求超时（${_timeout.inSeconds} 秒）：$path');
    } on http.ClientException catch (error) {
      throw NtuApiException('网络请求失败：${error.message}');
    }

    // http 会按响应头猜编码，正方偶尔不带 charset，强制 utf8 避免中文乱码。
    final text = _decodeUtf8(response);
    return NtuHttpResult(response.statusCode, text);
  }

  /// HTTP 客户端释放是同步的，这里只是为了满足接口的 `Future<void>`。
  @override
  Future<void> close() async {
    _client.close();
  }

  // ---------------------------------------------------------------------------
  // 内部实现（从原 ntu_api.dart 的 `_post` 原样搬过来）
  // ---------------------------------------------------------------------------

  /// `baseUrl` 去掉末尾的 `/`，例：`https://tdjw.ntu.edu.cn`
  String get _origin => baseUrl.replaceFirst(RegExp(r'/+$'), '');

  Uri _buildUri(String path, Map<String, String> query) {
    final uri = Uri.parse('$_origin$path');
    if (query.isEmpty) return uri;
    return uri.replace(queryParameters: query);
  }

  String _encodeForm(Map<String, String> form) => form.entries
      .map(
        (entry) =>
            '${Uri.encodeQueryComponent(entry.key)}='
            '${Uri.encodeQueryComponent(entry.value)}',
      )
      .join('&');

  String _decodeUtf8(http.Response response) {
    try {
      return utf8.decode(response.bodyBytes);
    } on FormatException {
      throw NtuProtocolException(
        '响应不是合法 UTF-8（${response.bodyBytes.length} 字节）',
      );
    }
  }
}

/// API 层统一异常：网络错误 / 超时 / 业务错误都收敛到它或它的子类。
class NtuApiException implements Exception {
  const NtuApiException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// 登录态失效（返回登录页 HTML、`login_slogin`、`还没有登录`），需要重新登录。
class NtuAuthExpiredException extends NtuApiException {
  const NtuAuthExpiredException([String message = '登录态已失效，请重新登录'])
      : super(message);
}

/// 没有该功能权限（响应 `"没有访问权限!"`）：通常是 `gnmkdm` 功能号不对或账号未开通。
class NtuPermissionException extends NtuApiException {
  const NtuPermissionException([String message = '没有访问权限，该账号可能未开通此功能'])
      : super(message);
}

/// 响应不是预期格式：非 JSON、JSON 结构变了、或模型解析失败。
class NtuProtocolException extends NtuApiException {
  const NtuProtocolException(super.message);
}
