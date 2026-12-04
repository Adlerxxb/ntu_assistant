import 'package:flutter/material.dart';

/// 设计 token（和原型保持一致，三端共用一套）
class AppColors {
  static const blue = Color(0xFF3D7EFF);
  static const red = Color(0xFFE5484D);
  static const green = Color(0xFF1F9E5E);

  static const lightBg = Color(0xFFF2F3F5);
  static const lightCard = Colors.white;
  static const lightInk = Color(0xFF121417);
  static const lightSub = Color(0xFF8A8F99);
  static const lightLine = Color(0xFFECEEF2);

  static const darkBg = Color(0xFF0F1115);
  static const darkCard = Color(0xFF1B1E24);
  static const darkInk = Color(0xFFF2F4F7);
  static const darkSub = Color(0xFF8A909B);
  static const darkLine = Color(0xFF282C34);

  /// 课程色块（背景, 文字）
  static const course = <List<Color>>[
    [Color(0xFFDCE9FB), Color(0xFF1B4F9C)],
    [Color(0xFFFDF0C8), Color(0xFF8A6A00)],
    [Color(0xFFDDF3E4), Color(0xFF1E6B3C)],
    [Color(0xFFFBDEDA), Color(0xFFA02C22)],
    [Color(0xFFE7E3FB), Color(0xFF4338A0)],
    [Color(0xFFFBE6D2), Color(0xFF8A4B12)],
  ];
}

class AppTheme {
  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.blue,
      brightness: brightness,
    ).copyWith(surface: isDark ? AppColors.darkCard : Colors.white);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
      splashFactory: InkSparkle.splashFactory,
      textTheme: const TextTheme(
        headlineLarge: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: .3),
        titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        bodySmall: TextStyle(fontSize: 12),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
    );
  }
}

/// 常用的卡片容器
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding, this.onTap});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final card = Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
    if (onTap == null) return card;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: card,
    );
  }
}
