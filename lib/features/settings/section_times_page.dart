import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/schedule_settings.dart';

/// 上课时间（12 节作息）设置：逐节改开始 / 结束时间。
///
/// 保存后写 SecureStorage 并 notifyListeners：课表左侧节次列、课程详情、
/// 空教室「当前节次」推算、系统日历写入时刻都会跟着换。
class SectionTimesPage extends StatefulWidget {
  const SectionTimesPage({super.key});

  @override
  State<SectionTimesPage> createState() => _SectionTimesPageState();
}

class _SectionTimesPageState extends State<SectionTimesPage> {
  late List<SectionTime> _times;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _times = List<SectionTime>.of(ScheduleSettings.instance.sectionTimes);
  }

  static TimeOfDay _toTimeOfDay(String hhmm) {
    final parts = hhmm.split(':');
    final hour = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 0 : 0;
    final minute = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
    return TimeOfDay(
      hour: hour.clamp(0, 23).toInt(),
      minute: minute.clamp(0, 59).toInt(),
    );
  }

  /// `07:50` 这种补零格式：字符串比较就是时间先后。
  static String _formatTime(TimeOfDay time) =>
      '${twoDigits(time.hour)}:${twoDigits(time.minute)}';

  Future<void> _pickTime(int index, {required bool isStart}) async {
    final current = _times[index];
    final picked = await showTimePicker(
      context: context,
      initialTime: _toTimeOfDay(isStart ? current.start : current.end),
      helpText: isStart ? '第 ${index + 1} 节开始时间' : '第 ${index + 1} 节结束时间',
      cancelText: '取消',
      confirmText: '确定',
      // 统一 24 小时制，和课表上显示的 07:50 一致
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final value = _formatTime(picked);
      _times[index] = isStart
          ? SectionTime(value, _times[index].end)
          : SectionTime(_times[index].start, value);
    });
  }

  /// 恢复默认作息并**立即保存**（以前只改输入框，用户不点保存就丢了）。
  Future<void> _restoreDefault() async {
    if (_saving) return;
    final defaults = List<SectionTime>.of(kDefaultSectionTimes);
    setState(() {
      _times = defaults;
      _saving = true;
    });
    await ScheduleSettings.instance.update(times: defaults);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已恢复默认作息并保存')));
  }

  /// 硬校验：每节必须 开始 < 结束；软校验：按顺序不重叠只提示、不阻止保存
  /// （有些校区的课间/午休本来就和时间表对不上，允许用户自己决定）。
  Future<void> _save() async {
    if (_saving) return;
    for (var i = 0; i < _times.length; i++) {
      if (_times[i].start.compareTo(_times[i].end) >= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('第 ${i + 1} 节：开始时间必须早于结束时间')),
        );
        return;
      }
    }

    final overlaps = <String>[];
    for (var i = 0; i < _times.length - 1; i++) {
      if (_times[i + 1].start.compareTo(_times[i].end) < 0) {
        overlaps.add(
          '第 ${i + 1} 节（${_times[i].end} 结束）与 '
          '第 ${i + 2} 节（${_times[i + 1].start} 开始）重叠',
        );
      }
    }
    if (overlaps.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('作息时间有重叠'),
          content: Text(
            '${overlaps.join('\n')}\n\n仍然保存吗？课表显示不受影响，'
            '只影响「当前节次」推算和日历写入时刻。',
            style: const TextStyle(fontSize: 13, height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('返回修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('仍然保存'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _saving = true);
    await ScheduleSettings.instance.update(times: _times);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存')),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final line = isDark ? AppColors.darkLine : AppColors.lightLine;

    return Scaffold(
      appBar: AppBar(
        title: const Text('上课时间'),
        titleTextStyle: TextStyle(
            fontSize: 17, fontWeight: FontWeight.w700, color: ink),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 9),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkCard : AppColors.lightCard,
                borderRadius: BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < _times.length; i++)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        border: i == _times.length - 1
                            ? null
                            : Border(bottom: BorderSide(color: line)),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 64,
                            child: Text('第 ${i + 1} 节',
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: ink)),
                          ),
                          const Spacer(),
                          _TimeChip(
                            time: _times[i].start,
                            onTap: () => _pickTime(i, isStart: true),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text('—',
                                style: TextStyle(fontSize: 12, color: sub)),
                          ),
                          _TimeChip(
                            time: _times[i].end,
                            onTap: () => _pickTime(i, isStart: false),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            AppCard(
              child: Text(
                '点时间改开始 / 结束（24 小时制）。改动会同步到课表左侧节次列、'
                '课程详情、空教室的「当前节次」推算，以及写入系统日历的时刻。\n'
                '教务系统默认作息：第 1 节 07:50 开始、第 12 节 20:50 结束。',
                style: TextStyle(fontSize: 11.5, height: 1.7, color: sub),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
          child: Row(
            children: [
              SizedBox(
                height: 48,
                child: OutlinedButton(
                  onPressed: _saving ? null : _restoreDefault,
                  child: const Text('恢复默认'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 可点的时间胶囊（点一下弹 showTimePicker）
class _TimeChip extends StatelessWidget {
  const _TimeChip({required this.time, required this.onTap});

  final String time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark
          ? AppColors.blue.withValues(alpha: 0.18)
          : AppColors.blue.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            time,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: isDark ? AppColors.darkInk : AppColors.blue,
            ),
          ),
        ),
      ),
    );
  }
}
