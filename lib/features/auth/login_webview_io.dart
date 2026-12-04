import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Android/iOS 的真实登录实现：
/// 内嵌 WebView 打开学校统一身份认证，用户自己输账号密码（App 不接触密码），
/// 认证通过后从原生 Cookie 管理器读出教务系统的 JSESSIONID 交给上层。
///
/// 为了排查「登录了但没反应」，这里做了三件事：
/// 1. 顶部实时显示当前页面地址；
/// 2. 自动尝试多个 Cookie URL（有些 SSO 跳转后 cookie path 不一样）；
/// 3. 右上角提供「我已登录」手动触发，不依赖自动判定。
class LoginWebView extends StatefulWidget {
  const LoginWebView({
    super.key,
    required this.onCookie,
    required this.onCancel,
  });

  /// 拿到 tdjw.ntu.edu.cn 的 Cookie（形如 "JSESSIONID=xxx; route=yyy"）
  /// 返回 true 表示上层已成功绑定并同步。
  final Future<bool> Function(String cookie) onCookie;
  final VoidCallback onCancel;

  @override
  State<LoginWebView> createState() => _LoginWebViewState();
}

class _LoginWebViewState extends State<LoginWebView> {
  static const _entryUrl = 'https://ehall.ntu.edu.cn/';

  /// 依次尝试这些 URL 读 Cookie（正方 JSESSIONID 的 path 是 /jwglxt，但不同入口可能不同）
  static const _cookieUrls = <String>[
    'https://tdjw.ntu.edu.cn/jwglxt/',
    'https://tdjw.ntu.edu.cn/',
    'https://tdjw.ntu.edu.cn/jwglxt/xtgl/',
  ];

  InAppWebViewController? _controller;
  double _progress = 0;
  bool _extracting = false;
  bool _done = false;
  bool _triedCampusRedirect = false;
  String _currentUrl = '';
  String _hint = '登录后会自动进入教务系统，检测到登录态就会同步课表';

  void _setHint(String text) {
    if (!mounted) return;
    setState(() => _hint = text);
  }

  bool _looksLikeLoginPage(String url) {
    final lower = url.toLowerCase();
    return lower.contains('login') || lower.contains('cas/') || lower.contains('sso');
  }

  /// 读 Cookie，返回 "k=v; k=v" 或空串
  Future<String> _readCookieHeader() async {
    final cookieManager = await CookieManager.instance();
    for (final url in _cookieUrls) {
      try {
        final cookies = await cookieManager.getCookies(url: WebUri(url));
        final header = cookies
            .where((c) => (c.name).isNotEmpty)
            .map((c) => '${c.name}=${c.value}')
            .join('; ');
        if (header.contains('JSESSIONID')) {
          // ignore: avoid_print
          print('[login] cookie found at $url (${cookies.length} cookies)');
          return header;
        }
      } catch (_) {
        // 换个 URL 继续试
      }
    }
    return '';
  }

  Future<void> _tryExtract({bool force = false}) async {
    if (_done || _extracting) return;
    _extracting = true;
    try {
      if (!force && _looksLikeLoginPage(_currentUrl)) {
        _setHint('当前在登录页，登录成功后会自动检测');
        return;
      }
      final header = await _readCookieHeader();
      if (header.isEmpty) {
        // 常见情况：用户停在「智慧通大」门户，还没点进教务系统。
        // 这里主动打开一次教务系统首页，如果统一身份认证已登录，SSO 会自动放行，
        // 加载完成后再抽取一次 Cookie。
        if (force && !_triedCampusRedirect) {
          _triedCampusRedirect = true;
          _setHint('检测不到教务系统登录态，正在尝试直接进入教务系统…');
          await _controller?.loadUrl(
            urlRequest: URLRequest(
              url: WebUri('https://tdjw.ntu.edu.cn/jwglxt/xtgl/index_initMenu.html'),
            ),
          );
          return;
        }
        _setHint('还没拿到教务系统的登录态。登录后请点进页面里的「教务系统」，'
            '或点右上角「我已登录」让我自动跳转过去。');
        return;
      }
      _setHint('已拿到登录会话，正在同步课表…');
      final accepted = await widget.onCookie(header);
      if (accepted) {
        _done = true;
        _setHint('登录成功，正在同步…');
      } else {
        _setHint('会话有效但同步失败，可点右上角「我已登录」重试');
      }
    } finally {
      _extracting = false;
    }
  }

  Future<void> _handleUri(WebUri? uri) async {
    if (uri == null) return;
    final url = uri.toString();
    if (url != _currentUrl && mounted) {
      setState(() => _currentUrl = url);
    }
    // ignore: avoid_print
    print('[login] load: $url');

    final parsed = Uri.tryParse(url);
    final host = parsed?.host ?? '';
    if (!host.endsWith('ntu.edu.cn')) {
      _setHint('当前页面不是学校域名：$host');
      return;
    }

    await _tryExtract();
    if (_done || _extracting) return;

    // 登录后通常停在「智慧通大」门户，需要再点一次教务系统。
    // 这里自动替用户跳一次（SSO 已登录的话会直接放行），只尝试一次。
    if (host == 'ehall.ntu.edu.cn' &&
        !_triedCampusRedirect &&
        !_looksLikeLoginPage(url)) {
      _triedCampusRedirect = true;
      _setHint('已登录智慧通大，正在自动进入教务系统…');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted || _done) return;
      await _controller?.loadUrl(
        urlRequest: URLRequest(
          url: WebUri('https://tdjw.ntu.edu.cn/jwglxt/xtgl/index_initMenu.html'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录教务系统'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: widget.onCancel,
        ),
        actions: [
          TextButton(
            onPressed: _done || _extracting ? null : () => _tryExtract(force: true),
            child: const Text('我已登录'),
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: () => _controller?.reload(),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: LinearProgressIndicator(
            value: _progress <= 0 || _progress >= 1 ? null : _progress,
            minHeight: 2,
            backgroundColor: isDark ? Colors.transparent : null,
          ),
        ),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: isDark ? const Color(0xFF1B1E24) : const Color(0xFFFFF7E6),
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _hint,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: isDark ? const Color(0xFFE8C766) : const Color(0xFF8A6A00),
                  ),
                ),
                if (_currentUrl.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    _currentUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: isDark ? const Color(0xFF8A909B) : const Color(0xFF9AA0A8),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(_entryUrl)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                thirdPartyCookiesEnabled: true,
                sharedCookiesEnabled: true,
                supportZoom: true,
                transparentBackground: true,
              ),
              onWebViewCreated: (controller) => _controller = controller,
              onProgressChanged: (controller, progress) {
                if (!mounted) return;
                setState(() => _progress = progress / 100);
              },
              onLoadStop: (controller, uri) => _handleUri(uri),
              onUpdateVisitedHistory: (controller, uri, isReload) => _handleUri(uri),
            ),
          ),
        ],
      ),
    );
  }
}
