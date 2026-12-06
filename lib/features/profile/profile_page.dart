import 'package:flutter/material.dart';

import '../../app/app_info.dart';
import '../../app/theme.dart';
import '../../data/course.dart';
import '../../data/course_repository.dart';
import '../../data/schedule_settings.dart';
import '../../schools/ntu/ntu_models.dart';
import '../../shared/session_gate.dart';
import '../about/about_page.dart';
import '../auth/login_page.dart';
import '../calendar/calendar_sync_page.dart';
import '../empty_room/empty_room_page.dart';
import '../settings/backup_page.dart';
import '../settings/section_times_page.dart';
import '../settings/semester_settings_page.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  void _soon(BuildContext context, String what) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$what：后续版本接入')));
  }

  Future<void> _openLogin(BuildContext context) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
  }

  Future<void> _openEmptyRooms(BuildContext context) async {
    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      await _openLogin(context);
      if (!context.mounted) return;
      if (!repo.isBound) return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const EmptyRoomPage()),
    );
  }

  Future<void> _sync(BuildContext context, {bool retried = false}) async {
    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      await _openLogin(context);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('正在同步课表…')));
    try {
      final result = await repo.sync();
      messenger.showSnackBar(SnackBar(content: Text('同步完成：${result.courseCount} 条课程安排')));
    } catch (e) {
      if (!context.mounted) return;
      if (isAuthExpired(e)) {
        // 自动重试只允许一次：重登后仍报失效时走普通失败提示，
        // 不再弹登录引导、也不再递归，避免「过期 → 登录 → 再过期」的死循环。
        if (retried) {
          messenger.showSnackBar(const SnackBar(content: Text('重新登录后同步仍失败，请稍后重试')));
          return;
        }
        // 登录过期是明确可引导的状态，先给一句人话，再弹重新登录对话框。
        messenger.showSnackBar(const SnackBar(content: Text('登录已过期，请重新登录')));
        final ok = await handleSessionExpired(context);
        if (ok && context.mounted) {
          // 重新登录成功后自动重试一次同步
          await _sync(context, retried: true);
        } else if (context.mounted) {
          // 用户点了「稍后」：以前这里直接 return，用户看到的只是「正在同步课表…」
          // 一直挂着、没有任何失败反馈，像是同步卡死。这里补一条明确的取消提示。
          messenger.showSnackBar(
            const SnackBar(content: Text('未重新登录，同步已取消')),
          );
        }
        return;
      }
      messenger.showSnackBar(SnackBar(content: Text('同步失败：$e')));
    }
  }

  Future<void> _unbind(BuildContext context) async {
    final repo = CourseRepository.instance;
    if (!repo.isBound) {
      _soon(context, '解除绑定');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解除绑定？'),
        content: const Text('会清掉本机保存的登录会话和课表缓存，下次需要重新登录。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('解除', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await repo.unbind();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已解除绑定')));
    }
  }

  Future<void> _openCalendarSync(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const CalendarSyncPage()),
    );
  }

  Future<void> _openSemesterSettings(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const SemesterSettingsPage()),
    );
  }

  Future<void> _openSectionTimes(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const SectionTimesPage()),
    );
  }

  Future<void> _openBackup(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const BackupPage()),
    );
  }

  Future<void> _openAbout(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const AboutPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 同时跟仓库和学期设置：同步完、设置改完都要立刻刷新这里的周次文案。
    return ListenableBuilder(
      listenable: Listenable.merge(
        [CourseRepository.instance, ScheduleSettings.instance],
      ),
      builder: (context, _) {
        final repo = CourseRepository.instance;
        final settings = ScheduleSettings.instance;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
        final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
        final week = settings.currentWeek();
        final totalWeeks = settings.semester.totalWeeks;
        final sectionCount = settings.sectionTimes.length;
        final firstStart =
            settings.sectionTimes.isEmpty ? '--:--' : settings.sectionTimes.first.start;
        final student = repo.student;
        // 会话有效但 `xsxx` 没返回时 student 为 null，姓名/首字都走这里兜底。
        final studentName = student?.name ?? '';

        return SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            children: [
              Text('我的',
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: ink)),
              const SizedBox(height: 12),
              if (!repo.isBound)
                AppCard(
                  onTap: () => _openLogin(context),
                  child: Row(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('还没绑定账号',
                              style: TextStyle(
                                  fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
                          const SizedBox(height: 3),
                          Text('登录教务系统后才能同步课表',
                              style: TextStyle(fontSize: 11.5, color: sub)),
                        ],
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.blue,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: const Text('去登录',
                            style: TextStyle(
                                fontSize: 12,
                                color: Colors.white,
                                fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                )
              else
                AppCard(
                  // 登录过期时整张卡片就是「重新登录」入口；正常状态不可点。
                  onTap: repo.sessionExpired ? () => _openLogin(context) : null,
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppColors.blue,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          _initial(studentName),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              studentName.isEmpty ? '已绑定教务系统' : studentName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w700, color: ink),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              // 登录过期比「学生信息待同步」更要紧：直接把副标题换成
                              // 重新登录引导，卡片本身也可点（见上面的 onTap）。
                              repo.sessionExpired
                                  ? '登录已过期，点这里重新登录'
                                  : _studentSubtitle(student),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: repo.sessionExpired ? AppColors.red : sub,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (student != null && student.studentNo.isNotEmpty)
                        Text(
                          _maskStudentNo(student.studentNo),
                          style: TextStyle(fontSize: 11.5, color: sub),
                        ),
                    ],
                  ),
                ),
              AppCard(
                onTap: () => _soon(context, '请假的入口在今日校园'),
                child: Row(
                  children: [
                    Text('该办的事',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.blue),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Text('检查选课评教',
                          style: TextStyle(fontSize: 11, color: AppColors.blue)),
                    ),
                  ],
                ),
              ),
              AppCard(
                onTap: () => _sync(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('同步教务处数据',
                                style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: ink)),
                            const SizedBox(height: 3),
                            Text(
                              _lastSyncText(repo.lastSyncAt),
                              style: TextStyle(fontSize: 11.5, color: sub),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Icon(Icons.refresh, size: 16, color: sub),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '课表已缓存在本机，启动时不再重新拉取；'
                      '超过 ${CourseRepository.autoSyncInterval.inHours} 小时或手动同步才会刷新。',
                      style: TextStyle(fontSize: 11, height: 1.6, color: sub),
                    ),
                  ],
                ),
              ),
              _GroupCard(
                rows: [
                  _RowData(
                    '学期设置',
                    '第 $week 周 / 共 $totalWeeks 周',
                    () => _openSemesterSettings(context),
                  ),
                  _RowData(
                    '校历',
                    settings.semesterName,
                    () => _soon(context, '校历'),
                  ),
                  _RowData('找空教室', '校区 · 教学楼 · 节次', () => _openEmptyRooms(context)),
                  _RowData(
                    '上课时间',
                    '$sectionCount 节次 · $firstStart 起',
                    () => _openSectionTimes(context),
                  ),
                ],
              ),
              _GroupCard(
                rows: [
                  _RowData(
                    '系统日历提醒',
                    '写进手机日历，靠系统提醒',
                    () => _openCalendarSync(context),
                  ),
                  _RowData(
                    '备份与恢复',
                    '复制备份码 / 从剪贴板恢复',
                    () => _openBackup(context),
                  ),
                  _RowData(
                    '关于与隐私',
                    '版本 / 隐私政策 / 免责声明',
                    () => _openAbout(context),
                  ),
                ],
              ),
              AppCard(
                child: Text(
                  '今天算第 $week 周（共 $totalWeeks 周）。'
                  '如果跟实际差一周，进「学期设置」把开学日期前后挪 7 天，'
                  '或者直接点「往前/往后挪 1 周」。',
                  style: TextStyle(fontSize: 11.5, height: 1.6, color: sub),
                ),
              ),
              if (repo.isBound)
                AppCard(
                  onTap: () => _unbind(context),
                  child: Center(
                    child: Text('解除绑定',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.red)),
                  ),
                ),
              AppCard(
                onTap: () => _soon(context, '清除缓存'),
                child: Text('清除本机缓存',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
              ),
              AppCard(
                onTap: () => _openAbout(context),
                child: Row(
                  children: [
                    Text('关于',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
                    const Spacer(),
                    // 版本号统一从 app_info.dart 取，别再写死（旧文案是原型期的 M3 v0.3.0）
                    Text(kAppVersionLabel, style: TextStyle(fontSize: 11.5, color: sub)),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 16, color: sub),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '数据来自学校教务系统，只做读取，不会提交任何申请、选课或修改。'
                '账号密码只在你手动登录时输入，App 不保存密码，只保存登录会话（加密存在本机）。',
                style: TextStyle(fontSize: 11, height: 1.6, color: sub),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 上次同步时间的口语化文案：[last] 为 null 表示从没同步过。
  ///
  /// 刚刚 / N 分钟前 / N 小时前（同一天）/ 昨天 HH:mm / `2026-12-01 09:09`。
  /// 时间来自仓库里的课表缓存时间（= 上次同步成功的时间），冷启动也能显示。
  static String _lastSyncText(DateTime? last) {
    if (last == null) return '还没同步过';
    final now = DateTime.now();
    final diff = now.difference(last);
    // 时钟回拨 / 缓存时间在未来：按「刚同步过」处理，别显示负数
    if (diff.isNegative || diff.inMinutes < 1) return '上次同步：刚刚';
    if (diff.inMinutes < 60) return '上次同步：${diff.inMinutes} 分钟前';
    if (_sameDay(now, last)) return '上次同步：${diff.inHours} 小时前';
    if (_sameDay(now.subtract(const Duration(days: 1)), last)) {
      return '上次同步：昨天 ${twoDigits(last.hour)}:${twoDigits(last.minute)}';
    }
    return '上次同步：${last.year.toString().padLeft(4, '0')}-'
        '${twoDigits(last.month)}-${twoDigits(last.day)} '
        '${twoDigits(last.hour)}:${twoDigits(last.minute)}';
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// 学号只显示前 4 位 + 后 2 位，避免肩窥
  static String _maskStudentNo(String no) {
    if (no.length <= 6) return no;
    return '${no.substring(0, 4)}****${no.substring(no.length - 2)}';
  }

  /// 头像里的首字。姓名缺失（`xsxx` 没返回）时给个占位，不要 substring 越界。
  static String _initial(String? name) {
    final text = (name ?? '').trim();
    if (text.isEmpty) return '✓';
    return text.substring(0, 1);
  }

  /// 班级 · 专业；学生信息缺失时提示去手动同步一次。
  static String _studentSubtitle(NtuStudentInfo? student) {
    const missing = '学生信息待同步，点「同步教务处数据」';
    if (student == null) return missing;
    final parts = [
      if (student.className.isNotEmpty) student.className,
      if (student.major.isNotEmpty) student.major,
    ];
    return parts.isEmpty ? missing : parts.join(' · ');
  }
}

class _RowData {
  const _RowData(this.label, this.value, this.onTap);
  final String label;
  final String value;
  final VoidCallback onTap;
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.rows});

  final List<_RowData> rows;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final line = isDark ? AppColors.darkLine : AppColors.lightLine;

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: rows[i].onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                decoration: BoxDecoration(
                  border: i == rows.length - 1
                      ? null
                      : Border(bottom: BorderSide(color: line)),
                ),
                child: Row(
                  children: [
                    Text(rows[i].label,
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w600, color: ink)),
                    const Spacer(),
                    Text(rows[i].value, style: TextStyle(fontSize: 11.5, color: sub)),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 16, color: sub),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
