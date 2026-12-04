import 'package:flutter/material.dart';

import '../app/theme.dart';

class PlaceholderPage extends StatelessWidget {
  const PlaceholderPage({
    super.key,
    required this.title,
    required this.icon,
    required this.description,
  });

  final String title;
  final IconData icon;
  final String description;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: TextStyle(
                    fontSize: 30, fontWeight: FontWeight.w800, color: ink)),
            const SizedBox(height: 24),
            Center(
              child: Column(
                children: [
                  Icon(icon, size: 44, color: sub),
                  const SizedBox(height: 14),
                  Text(
                    title,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ink),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, height: 1.6, color: sub),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
