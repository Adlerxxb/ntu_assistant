import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/schedule_settings.dart';

/// 学期设置：学期名称、开学日期、总周数，以及「当前周」的人工校正。
///
/// 保存后写 SecureStorage 并 notifyListeners，AppShell 收到通知整棵树重建：
/// 课表、空教室、我的页、系统日历写入会一起换成新设置。
class SemesterSettingsPage extends StatefulWidget {
  const SemesterSettingsPage({super.key});

  @override
  State<SemesterSettingsPage> createState() => _SemesterSettingsPageState();
}

class _SemesterSettingsPageState extends State<SemesterSettingsPage> {
  late final TextEditingController _nameController;
  late DateTime _start;
  late int _totalWeeks;
  late int _weekOffset;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final settings = ScheduleSettings.instance;
    _nameController = TextEditingController(text: settings.semesterName);
    _start = settings.semesterStart;
    _totalWeeks = settings.totalWeeks;
    _weekOffset = settings.weekOffset;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  /// 只按页面上的临时值预览，不写回设置：一边挪一边就能看到第几周变化。
  Semester get _previewSemester => Semester(
        name: _nameController.text.trim(),
        start: _start,
        totalWeeks: _totalWeeks,
      );

  int get _dateWeek => _previewSemester.weekOf(DateTime.now());

  int get _previewWeek => (_dateWeek + _weekOffset).clamp(1, _totalWeeks).toInt();

  String get _startText =>
      '${_start.year}.${twoDigits(_start.month)}.${twoDigits(_start.day)}'
      '（周${kWeekdayNames[_start.weekday - 1]}）';

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '选择开学日期（第一周周一）',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) return;
    // 学期模型以「第一周周一」为基准：Semester.weekStart / dateOf 都是
    // 「start + 7 天 × n」，课表表头的周一..周日、校历的「第 N 周 起止日期」
    // 全都按这个前提推。用户点到周二~周日时先对齐到该周周一，否则整套日期
    // 会整体错位（例如选周三开学，表头却把周三标成周一、本周高亮也差一天）。
    final monday = picked.subtract(Duration(days: picked.weekday - 1));
    final start = DateTime(monday.year, monday.month, monday.day);
    setState(() => _start = start);
    if (start.day != picked.day ||
        start.month != picked.month ||
        start.year != picked.year) {
      final date =
          '${start.year}.${twoDigits(start.month)}.${twoDigits(start.day)}';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('开学日期已对齐到本周周一：$date')),
        );
    }
  }

  void _moveWeek(int delta) {
    setState(() {
      _weekOffset = (_weekOffset + delta)
          .clamp(-ScheduleSettings.maxWeekOffset, ScheduleSettings.maxWeekOffset)
          .toInt();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('学期名称不能为空')),
      );
      return;
    }
    setState(() => _saving = true);
    await ScheduleSettings.instance.update(
      name: name,
      start: _start,
      totalWeeks: _totalWeeks,
      weekOffset: _weekOffset,
    );
    if (!mounted) return;
    // 用根 ScaffoldMessenger：SnackBar 在 pop 之后还能显示在原页面上。
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存')),
    );
    Navigator.of(context).pop();
  }

  /// 恢复教务校历默认值（2026-08-31 开学 / 19 周 / 无人工校正）并立刻保存。
  Future<void> _restoreDefaults() async {
    if (_saving) return;
    await ScheduleSettings.instance.resetToDefault();
    if (!mounted) return;
    setState(() {
      _nameController.text = ScheduleSettings.instance.semesterName;
      _start = ScheduleSettings.instance.semesterStart;
      _totalWeeks = ScheduleSettings.instance.totalWeeks;
      _weekOffset = ScheduleSettings.instance.weekOffset;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已恢复默认学期设置并保存')));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return Scaffold(
      appBar: AppBar(
        title: const Text('学期设置'),
        titleTextStyle: TextStyle(
            fontSize: 17, fontWeight: FontWeight.w700, color: ink),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('学期名称',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600, color: sub)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _nameController,
                    textInputAction: TextInputAction.done,
                    style: TextStyle(fontSize: 14.5, color: ink),
                    decoration: const InputDecoration(
                      hintText: '例如：2026-2027 学年第一学期',
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
            AppCard(
              onTap: _pickStartDate,
              child: Row(
                children: [
                  Text('开学日期',
                      style: TextStyle(
                          fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
                  const Spacer(),
                  Text(_startText,
                      style: TextStyle(fontSize: 12, color: sub)),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 16, color: sub),
                ],
              ),
            ),
            AppCard(
              child: Row(
                children: [
                  Text('总周数',
                      style: TextStyle(
                          fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
                  const Spacer(),
                  _RoundButton(
                    icon: Icons.remove,
                    enabled: _totalWeeks > ScheduleSettings.minTotalWeeks,
                    onTap: () => setState(() => _totalWeeks--),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text('$_totalWeeks 周',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: ink)),
                  ),
                  _RoundButton(
                    icon: Icons.add,
                    enabled: _totalWeeks < ScheduleSettings.maxTotalWeeks,
                    onTap: () => setState(() => _totalWeeks++),
                  ),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('当前周',
                          style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: ink)),
                      const Spacer(),
                      Text('第 $_previewWeek 周',
                          style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.blue)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _weekOffset == 0
                        ? '按开学日期算是第 $_previewWeek 周'
                        : '按开学日期算是第 $_dateWeek 周，'
                            '人工 ${_weekOffset > 0 ? '往后' : '往前'}挪了 ${_weekOffset.abs()} 周',
                    style: TextStyle(fontSize: 11, color: sub),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton(
                        onPressed: _weekOffset > -ScheduleSettings.maxWeekOffset
                            ? () => _moveWeek(-1)
                            : null,
                        child: const Text('往前挪 1 周'),
                      ),
                      OutlinedButton(
                        onPressed: _weekOffset < ScheduleSettings.maxWeekOffset
                            ? () => _moveWeek(1)
                            : null,
                        child: const Text('往后挪 1 周'),
                      ),
                      TextButton(
                        onPressed: _weekOffset == 0
                            ? null
                            : () => setState(() => _weekOffset = 0),
                        child: const Text('重置为按日期算'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            AppCard(
              child: Text(
                '教务校历：2026-08-31 开学，共 19 周。\n'
                '周次不对时，优先把开学日期前后挪 7 天；只是当前周差一点'
                '（比如校历按教学周、教务按自然周），用「往前/往后挪 1 周」校正，'
                '课表、空教室、我的页、系统日历都会按同一个当前周走。\n'
                '保存后如需写日历，去「我的 → 系统日历提醒」重新写入一次。',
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
                  onPressed: _saving ? null : _restoreDefaults,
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

/// 小圆形加减按钮（总周数步进器用）
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    return SizedBox(
      width: 34,
      height: 34,
      child: Material(
        color: isDark ? AppColors.darkBg : AppColors.lightBg,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Icon(
            icon,
            size: 17,
            color: enabled ? ink : sub.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}
