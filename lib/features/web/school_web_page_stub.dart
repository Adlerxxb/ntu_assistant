import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// Web 端的占位实现：浏览器里不能再嵌第三方网页。
///
/// 除了 WebView 本身在 Web 上没有实现之外，学校外站通常还带
/// X-Frame-Options / CSP，就算硬塞 iframe 也会被拦成白屏。
/// 所以这里只显示标题和可选中复制的地址，让用户自己开浏览器。
///
/// 通过条件导出选择实现：
/// `school_web_page_stub.dart if (dart.library.io) school_web_page_io.dart`
class SchoolWebPage extends StatelessWidget {
  const SchoolWebPage({super.key, required this.url, required this.title});

  /// 要打开的完整地址（如 `https://jwc.ntu.edu.cn/`）
  final String url;

  /// 顶部标题
  final String title;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Web 版不支持内嵌网页，请在电脑/手机浏览器打开：',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 1.7, color: sub),
                ),
                const SizedBox(height: 10),
                // 可选中复制：Web 预览下用户能直接复制到浏览器打开
                SelectableText(
                  url,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.6,
                    color: AppColors.blue,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
