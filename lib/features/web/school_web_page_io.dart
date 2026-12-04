import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Android/iOS 的通用外链页：内嵌 WebView 打开学校网页，纯展示。
///
/// 不抽 Cookie、不注入 JS：这里只当「浏览器」用，登录态和页面脚本都交给
/// WebView 自己处理（和登录页的 `LoginWebView` 是两个用途，别混）。
///
/// 外站可能有 X-Frame-Options / CSP，但那是 iframe 的限制，WebView 直接
/// 加载页面不受影响。
class SchoolWebPage extends StatelessWidget {
  const SchoolWebPage({super.key, required this.url, required this.title});

  /// 要打开的完整地址（如 `https://jwc.ntu.edu.cn/`）
  final String url;

  /// 顶部标题
  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: InAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(url)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          thirdPartyCookiesEnabled: true,
          sharedCookiesEnabled: true,
        ),
      ),
    );
  }
}
