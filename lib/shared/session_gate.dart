import 'package:flutter/material.dart';

import '../features/auth/login_page.dart';
import '../schools/ntu/ntu_api.dart';

/// 捕获到登录失效时调用：弹「登录已过期」对话框，用户确认后打开登录页。
/// 返回 true 表示用户已重新登录成功（调用方可重试原操作）。
Future<bool> handleSessionExpired(BuildContext context) async {
  final relogin = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('登录已过期'),
      content: const Text('教务系统的登录会话已失效，重新登录后即可继续。'),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('稍后')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('重新登录')),
      ],
    ),
  );
  if (relogin != true || !context.mounted) return false;
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => const LoginPage()),
  );
  return result == true;
}

/// 判断一个异常是不是「登录失效」
bool isAuthExpired(Object error) => error is NtuAuthExpiredException;
