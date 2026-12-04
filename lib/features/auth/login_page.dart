import 'package:flutter/material.dart';

import '../../data/course_repository.dart';
import 'login_webview_stub.dart'
    if (dart.library.io) 'login_webview_io.dart';

/// 登录页：Android/iOS 走内嵌 WebView，Web 端显示提示。
///
/// 登录成功后：绑定 Cookie → 同步课表 → 写入安全存储 → 返回 true。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  bool _saving = false;

  /// 把 WebView 抽到的 Cookie 交给仓库绑定；返回值告诉 WebView 要不要再重试。
  Future<bool> _handleCookie(String cookie) async {
    if (_saving) return false;
    setState(() => _saving = true);
    try {
      final result = await CourseRepository.instance.bindWithCookie(cookie);
      if (!mounted) return true;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('登录成功，已同步 ${result.courseCount} 条课程安排')),
      );
      Navigator.of(context).pop(true);
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('同步失败：$e\n（可点右上角刷新重试，不用重新输账号）')),
      );
      // 返回 false：WebView 不会锁死，刷新/跳页后会再抽一次 Cookie 重试。
      return false;
    }
  }

  void _cancel() {
    if (_saving) return;
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        LoginWebView(onCookie: _handleCookie, onCancel: _cancel),
        if (_saving)
          Positioned.fill(
            child: ColoredBox(
              color: const Color(0x66000000),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      SizedBox(height: 12),
                      Text('正在同步课表…', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
