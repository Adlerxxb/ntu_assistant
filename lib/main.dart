import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app/app_shell.dart';
import 'app/day_ticker.dart';
import 'app/theme.dart';
import 'data/course_repository.dart';
import 'data/schedule_settings.dart';

/// 最近一次未捕获异常的文本（只在 debug 的兜底错误界面里展示）。
///
/// 不落盘、不上报、不给 release 用户看：只是让开发/内测时能一眼看到出了
/// 什么错，同时避免把异常对象一直攒在内存里。
String? _lastError;

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // 框架异常：保留默认的控制台输出（release 包里走系统的崩溃上报），
  // 同时留一份文本给下面的兜底界面。
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    _lastError = details.exceptionAsString();
  };

  // 渲染异常不再显示红屏 / 灰块，换成友好的错误提示界面
  //（只在 release/profile 里生效；`flutter test` 不受影响）。
  ErrorWidget.builder =
      (FlutterErrorDetails details) => const _FriendlyErrorWidget();

  // 异步未捕获异常（Future / 平台回调里抛出的）：返回 false = 不吞错，
  // 框架会继续按默认流程报告，只是 App 不会因此直接闪退。
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    return false;
  };

  runApp(const NtuApp());

  // 跨天/回前台时通知界面重算日期（否则后台挂一夜再打开，今天/第几周还是昨天）
  DayTicker.instance.start();

  // 等第一帧渲染完再恢复会话：桥接传输层要创建隐藏 WebView，
  // 太早创建时 Android 侧插件可能还没 attach，会静默失败。
  //
  // 注意 restoreFromStore 现在是「缓存优先」：读完本机课表缓存就返回（课表秒出），
  // 联网刷新在后台由 autoSyncIfStale 触发，不会阻塞启动；网络失败 / 登录失效都被
  // 它内部吞掉并保留缓存，所以这里不需要再包 try/catch。
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    // 先读学期/作息设置：读完 notifyListeners，AppShell 整棵树重建，
    // 课表、空教室、我的页立刻用上用户改过的开学日期和作息。
    await ScheduleSettings.instance.load();
    await CourseRepository.instance.restoreFromStore();
  });
}

class NtuApp extends StatelessWidget {
  const NtuApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '通大课表',
      debugShowCheckedModeBanner: false,
      // 中文本地化：日期/时间选择器要显示「2026年8月31日」「07:50」这种
      // 中文 + 阿拉伯数字，而不是英文月份、AM/PM。
      locale: const Locale('zh', 'CN'),
      supportedLocales: const <Locale>[
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: const _ResponsiveFrame(child: AppShell()),
    );
  }
}

/// 手机宽度 ≤ 480 时铺满；在电脑浏览器里预览时，居中成一个手机框
class _ResponsiveFrame extends StatelessWidget {
  const _ResponsiveFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= 480) return child;
        return ColoredBox(
          color: isDark ? const Color(0xFF07080A) : const Color(0xFFDDE0E6),
          child: Center(
            child: SizedBox(
              width: 430,
              height: constraints.maxHeight,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 渲染异常时的兜底界面：不再显示红屏，只告诉用户「页面出错了、返回上一页重试」。
///
/// 刻意不用 Scaffold / Material / Theme / MediaQuery：这个界面可能被插入到
/// MaterialApp 之外的节点（例如 MaterialApp 自身 build 失败时），所以配色直接
/// 读 [PlatformDispatcher.platformBrightness]，布局自带 Directionality，
/// 保证深色 / 浅色下都能正常显示、且不会因为缺祖先节点二次崩溃。
class _FriendlyErrorWidget extends StatelessWidget {
  const _FriendlyErrorWidget();

  @override
  Widget build(BuildContext context) {
    final isDark =
        PlatformDispatcher.instance.platformBrightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBg : AppColors.lightBg;
    final card = isDark ? AppColors.darkCard : AppColors.lightCard;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: bg,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.sentiment_dissatisfied_outlined,
                    size: 34,
                    color: sub,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '页面出错了',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '返回上一页重试；如果一直出现，请重启 App 再试。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, height: 1.6, color: sub),
                  ),
                  if (kDebugMode && _lastError != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      '调试信息：$_lastError',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 10.5, height: 1.5, color: sub),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
