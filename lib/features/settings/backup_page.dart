import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../data/backup_service.dart';
import '../../data/course_repository.dart';
import '../../data/schedule_settings.dart';

/// 备份与恢复：把本机手工数据 + 学期/作息设置导出成一段「备份码」文本，
/// 或者从剪贴板粘回来覆盖恢复。
///
/// 备份码里只有本机设置与手工课，不含登录会话、学号姓名和教务缓存，
/// 所以可以放心存到备忘录 / 微信文件传输助手。
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  /// 最近一次生成的备份码前 80 个字符（只用于页面预览，不落盘）
  String? _preview;

  /// 生成 / 恢复过程中禁用按钮，避免连点弹两个确认框
  bool _busy = false;

  void _setBusy(bool value) {
    if (!mounted) return;
    setState(() => _busy = value);
  }

  Future<void> _copyBackup() async {
    if (_busy) return;
    _setBusy(true);
    final code = buildBackupCode(
      localCourseJson: CourseRepository.instance.exportLocalBackup(),
      scheduleJson: ScheduleSettings.instance.exportBackup(),
    );
    try {
      await Clipboard.setData(ClipboardData(text: code));
    } catch (e) {
      _setBusy(false);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('复制备份码失败：$e')));
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _preview = code.length > 80 ? code.substring(0, 80) : code;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已复制备份码（约 ${code.length} 字）')));
  }

  Future<void> _restoreFromClipboard() async {
    if (_busy) return;
    _setBusy(true);

    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } catch (e) {
      _setBusy(false);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('读取剪贴板失败：$e')));
      return;
    }
    if (!mounted) return;

    final text = (data?.text ?? '').trim();
    if (text.isEmpty) {
      _setBusy(false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('剪贴板里没有文本')));
      return;
    }

    final preview = parseBackupCode(text);
    if (preview.error != null) {
      _setBusy(false);
      await _showErrorDialog(preview.error!);
      return;
    }

    final confirmed = await _confirmRestore(preview);
    if (!mounted) return;
    if (confirmed != true) {
      _setBusy(false);
      return;
    }

    try {
      await applyBackup(preview, code: text);
    } catch (e) {
      _setBusy(false);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('恢复失败：$e')));
      return;
    }
    _setBusy(false);
    if (!mounted) return;
    // 恢复后本机数据已经变了，旧预览不再代表当前状态，清掉避免误导
    setState(() => _preview = null);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已恢复备份')));
  }

  Future<bool?> _confirmRestore(BackupPreview preview) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('恢复备份？'),
        content: Text(
          '将覆盖本机数据：\n'
          '· 手工课 ${preview.customCount} 门\n'
          '· 隐藏课程 ${preview.hiddenCount} 条\n'
          '· 本周调课 ${preview.weeklySkipCount} 条\n'
          '· 学期：${preview.semesterName}'
          '（${preview.semesterStart} · 共 ${preview.totalWeeks} 周）\n\n'
          '当前本机的手工数据会被替换，确定恢复吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
  }

  Future<void> _showErrorDialog(String message) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('无法恢复'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return Scaffold(
      appBar: AppBar(
        title: const Text('备份与恢复'),
        titleTextStyle: TextStyle(
            fontSize: 17, fontWeight: FontWeight.w700, color: ink),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
          children: [
            AppCard(
              child: Text(
                '只备份本机数据（手工课 / 调课 / 隐藏记录 / 学期与作息设置），'
                '不含学号、姓名、密码、Cookie；换手机或重装 App 时用。\n'
                '备份码是一段文本，可以粘贴到备忘录、微信文件传输助手保存。',
                style: TextStyle(fontSize: 12.5, height: 1.7, color: sub),
              ),
            ),
            AppCard(
              onTap: _busy ? null : _copyBackup,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('复制备份码',
                            style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: ink)),
                        const SizedBox(height: 3),
                        Text('生成并复制到剪贴板',
                            style: TextStyle(fontSize: 11.5, color: sub)),
                      ],
                    ),
                  ),
                  Icon(Icons.copy_rounded, size: 18, color: AppColors.blue),
                ],
              ),
            ),
            if (_preview != null)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('备份码预览（前 80 个字符）',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: sub)),
                    const SizedBox(height: 6),
                    SelectableText(
                      _preview!,
                      style: TextStyle(fontSize: 11, height: 1.5, color: ink),
                    ),
                  ],
                ),
              ),
            AppCard(
              onTap: _busy ? null : _restoreFromClipboard,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('从剪贴板恢复',
                            style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: ink)),
                        const SizedBox(height: 3),
                        Text('粘贴备份码并确认覆盖',
                            style: TextStyle(fontSize: 11.5, color: sub)),
                      ],
                    ),
                  ),
                  Icon(Icons.content_paste_rounded,
                      size: 18, color: AppColors.blue),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '恢复只影响本机数据，不影响教务系统里的课表；'
              '恢复后记得去「系统日历提醒」重新写入日历。',
              style: TextStyle(fontSize: 11, height: 1.6, color: sub),
            ),
          ],
        ),
      ),
    );
  }
}
