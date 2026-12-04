import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/course_repository.dart';
import '../../data/schedule_settings.dart';
import '../auth/login_page.dart';
import 'calendar_sync.dart';

/// 系统日历提醒设置页：
/// 把课表写成系统默认日历里的事件，靠日历自带的提醒响（不依赖 App 后台）。
class CalendarSyncPage extends StatefulWidget {
  const CalendarSyncPage({super.key});

  @override
  State<CalendarSyncPage> createState() => _CalendarSyncPageState();
}

class _CalendarSyncPageState extends State<CalendarSyncPage> {
  static const _leadOptions = <int>[10, 15, 30, 60];

  int _minutesBefore = 30;
  bool _busy = false;
  String? _error;
  CalendarSyncResult? _result;

  /// 写入进度（只在写入过程中有值），null 表示还没开始写
  int? _progressDone;
  int? _progressTotal;

  int get _eventCount {
    final repo = CourseRepository.instance;
    final totalWeeks = ScheduleSettings.instance.semester.totalWeeks;
    var count = 0;
    for (final course in repo.courses) {
      for (var week = 1; week <= totalWeeks; week++) {
        if (course.activeIn(week)) count++;
      }
    }
    return count;
  }

  Future<void> _openLogin() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
    if (mounted) setState(() {});
  }

  Future<void> _writeToCalendar() async {
    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      await _openLogin();
      return;
    }
    // 空课表不能去「覆盖」日历，否则会把已写入的课表删光。
    if (_eventCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有可写入的课程，先在「我的 → 同步教务处数据」同步一次')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('写入系统日历？'),
        content: Text(
          '会把接下来 ${ScheduleSettings.instance.semester.totalWeeks} 周、约 $_eventCount 条课程写进系统默认日历，'
          '每条带课前 $_leadLabel 提醒。\n\n'
          '写入期间请别退出；全部写成功后才会清掉上一次写入的旧事件。',
          style: const TextStyle(fontSize: 13, height: 1.6),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('写入')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
      _result = null;
      _progressDone = null;
      _progressTotal = null;
    });
    try {
      final result = await CalendarSyncService().replaceTimetable(
        courses: repo.courses,
        totalWeeks: ScheduleSettings.instance.semester.totalWeeks,
        semesterStart: ScheduleSettings.instance.semester.start,
        minutesBefore: _minutesBefore,
        onProgress: (done, total) {
          if (!mounted) return;
          // 每 5 条刷一次进度就行，别为了 300+ 次 setState 掉帧。
          if (done != total && done % 5 != 0) return;
          setState(() {
            _progressDone = done;
            _progressTotal = total;
          });
        },
      );
      // 写成功了 = 日历与当前课表一致。markCalendarSynced 不依赖 context，
      // 要放在 mounted 检查之前：否则用户写入途中退出页面，dirty 会一直留着。
      await repo.markCalendarSynced();
      if (!mounted) return;
      setState(() {
        _result = result;
        _busy = false;
        _progressDone = null;
        _progressTotal = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
        _progressDone = null;
        _progressTotal = null;
      });
    }
  }

  Future<void> _clearCalendar() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除日历里的课表？'),
        content: const Text('只会删除本 App 写入的事件（标题以【通大课表】开头），其他日程不受影响。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清除', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
      _result = null;
      _progressDone = null;
      _progressTotal = null;
    });
    try {
      final deleted = await CalendarSyncService().clearTimetable();
      // 用户主动清空日历 = 与当前课表「一致地没有事件」，不算待同步。
      // 同样不依赖 context，放在 mounted 检查之前，避免中途退出丢掉这一步。
      await CourseRepository.instance.markCalendarSynced();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _result = CalendarSyncResult(created: 0, deleted: deleted, calendarName: null);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  String get _leadLabel => _minutesBefore >= 60 ? '${_minutesBefore ~/ 60} 小时' : '$_minutesBefore 分钟';

  @override
  Widget build(BuildContext context) {
    final repo = CourseRepository.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return Scaffold(
      appBar: AppBar(title: const Text('系统日历提醒')),
      body: ListenableBuilder(
        listenable: repo,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (repo.calendarDirty)
                Container(
                  margin: const EdgeInsets.only(bottom: 9),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF3A2A12) : const Color(0xFFFFF4E5),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDark ? const Color(0xFF6B4A12) : const Color(0xFFFFD9A8),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 18, color: Color(0xFFE08A3C)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '课表有变动（新增或删除了课程），系统日历还是旧的。'
                          '点下方「写入系统日历」重新同步一次即可。',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.6,
                            color: isDark ? const Color(0xFFE8C766) : const Color(0xFF8A6A00),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('提醒交给手机日历',
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
                    const SizedBox(height: 6),
                    Text(
                      '把课表写成系统默认日历里的事件，每条带一个课前提醒。'
                      '日历是系统级应用，不会像后台 App 那样被杀，所以不需要保活设置。',
                      style: TextStyle(fontSize: 12, height: 1.6, color: sub),
                    ),
                  ],
                ),
              ),
              if (!CalendarSyncService.isSupported)
                AppCard(
                  child: Text('Web 版不支持系统日历，请用 Android 手机运行',
                      style: TextStyle(fontSize: 12.5, color: AppColors.red)),
                )
              else if (!repo.isBound)
                AppCard(
                  onTap: _openLogin,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('还没登录教务系统，先登录再写入课表',
                            style: TextStyle(fontSize: 13, color: ink)),
                      ),
                      const SizedBox(width: 8),
                      Text('去登录', style: TextStyle(fontSize: 13, color: AppColors.blue)),
                    ],
                  ),
                )
              else ...[
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('课前提醒时间',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: ink)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final minutes in _leadOptions)
                            ChoiceChip(
                              label: Text(minutes >= 60
                                  ? '${minutes ~/ 60} 小时'
                                  : '$minutes 分钟'),
                              selected: _minutesBefore == minutes,
                              onSelected: _busy
                                  ? null
                                  : (_) => setState(() => _minutesBefore = minutes),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _eventCount == 0
                            ? '没有可写入的课程，先在「我的 → 同步教务处数据」同步一次'
                            : '将写入：${repo.courses.length} 门课 · 约 $_eventCount 条事件 · '
                                '覆盖 ${ScheduleSettings.instance.semester.totalWeeks} 周',
                        style: TextStyle(fontSize: 11.5, color: sub),
                      ),
                    ],
                  ),
                ),
                AppCard(
                  onTap: _busy ? null : _writeToCalendar,
                  child: Row(
                    children: [
                      Text('写入系统日历',
                          style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: _busy ? sub : ink)),
                      const Spacer(),
                      if (_busy) ...[
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _progressTotal == null
                              ? '准备中…'
                              : _progressDone == _progressTotal
                                  ? '正在清理旧事件…'
                                  : '${_progressDone ?? 0}/${_progressTotal!} 条',
                          style: TextStyle(fontSize: 11.5, color: sub),
                        ),
                      ] else
                        Icon(Icons.chevron_right, size: 16, color: sub),
                    ],
                  ),
                ),
                AppCard(
                  onTap: _busy ? null : _clearCalendar,
                  child: Text('清除日历里的课表',
                      style: TextStyle(fontSize: 14.5, color: _busy ? sub : AppColors.red)),
                ),
                if (_error != null)
                  AppCard(
                    child: Text(_error!,
                        style: const TextStyle(fontSize: 12, height: 1.6, color: AppColors.red)),
                  ),
                if (_result != null)
                  AppCard(
                    child: Text(
                      [
                        if (_result!.created > 0) '已写入 ${_result!.created} 条事件',
                        if (_result!.deleted > 0) '已清除 ${_result!.deleted} 条旧事件',
                        if (_result!.calendarName != null) '目标日历：${_result!.calendarName}',
                        if (_result!.created == 0 && _result!.deleted == 0) '没有需要处理的事件',
                      ].join('\n'),
                      style: TextStyle(fontSize: 12.5, height: 1.7, color: ink),
                    ),
                  ),
                AppCard(
                  child: Text(
                    '提示：\n'
                    '· 写入的是「默认日历」，会被你手机账号（小米云 / 华为云 / Google）同步，介意的话可在日历 App 里新建一个本地日历再重新写入；\n'
                    '· 课表变动后重新点一次「写入系统日历」即可：新课表全部写成功后才会清掉旧事件，'
                    '中途失败不会把旧课表清空；\n'
                    '· 首次会请求日历权限，拒绝后需要去系统设置里手动开启。',
                    style: TextStyle(fontSize: 11.5, height: 1.7, color: sub),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
