import 'package:flutter/material.dart';

/// Web 端的占位实现：内嵌 WebView 只在 Android/iOS 可用。
///
/// 通过条件导入选择实现：
/// `import 'login_webview_stub.dart' if (dart.library.io) 'login_webview_io.dart';`
class LoginWebView extends StatelessWidget {
  const LoginWebView({
    super.key,
    required this.onCookie,
    required this.onCancel,
  });

  /// 拿到 tdjw.ntu.edu.cn 的 Cookie（形如 "JSESSIONID=xxx; route=yyy"）。
  ///
  /// 返回 true 表示上层已经成功绑定（不必再抽 Cookie）；返回 false 时
  /// 上层会等下一次页面加载 / 刷新再试。
  final Future<bool> Function(String) onCookie;

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('登录教务系统'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: onCancel,
        ),
      ),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(28),
          child: Text(
            'Web 版不支持在页面内登录教务系统。\n请用 Android 手机运行本 App 完成登录。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, height: 1.7),
          ),
        ),
      ),
    );
  }
}
