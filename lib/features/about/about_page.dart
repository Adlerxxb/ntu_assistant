import 'package:flutter/material.dart';

import '../../app/app_info.dart';
import '../../app/theme.dart';
import '../../data/course_repository.dart';
import '../../data/schedule_settings.dart';

/// 关于页：版本信息、隐私政策、免责声明、本机数据说明、开源组件与清除本机数据。
///
/// 内测 / 上架材料集中放在这一页，从「我的 → 关于 / 关于与隐私」进入。
/// 所有文案都写在代码里，不联网、不读用户数据，也不含任何真实个人信息示例。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;

    return Scaffold(
      appBar: AppBar(
        title: const Text('关于'),
        titleTextStyle: TextStyle(
            fontSize: 17, fontWeight: FontWeight.w700, color: ink),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
          children: const [
            _AppInfoCard(),
            _ExpandableTextCard(title: '隐私政策', body: _privacyPolicy),
            _ExpandableTextCard(title: '免责声明', body: _disclaimer),
            _LocalDataCard(),
            _OpenSourceCard(),
            _ClearAllDataCard(),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 文案（纯字符串常量：方便逐字核对，改文案不用翻 UI 代码）
// ---------------------------------------------------------------------------

/// 隐私政策全文（页内展开显示）
const String _privacyPolicy = '''本 App 是个人开发的非官方工具，只在本机处理数据，没有服务器，也不收集你的个人信息。

1. 账号与登录：你在 App 内嵌的教务系统网页里自行登录，App 只保存登录后的 Cookie（用于后续查询），保存在手机系统的加密存储中，不会上传到任何地方。
2. 教务数据：课表会缓存一份在本机（只含课程名、教师、教室、上课周次，不含学号、姓名），用于启动时快速显示；成绩、考试、空教室等实时从南通大学教务系统读取，不在本机缓存。解除绑定或「清除本机全部数据」会同时删除课表缓存，退出登录/解绑会删除 Cookie。
3. 本机数据：你手动添加的课程、调课记录、学期与作息设置只保存在本机，可通过「备份与恢复」自行导出；清除本机数据会全部删除。
4. 权限：App 仅使用网络（访问教务系统）和日历读写（写入上课提醒）权限，不申请通讯录、相册、定位等权限。''';

/// 免责声明全文（页内展开显示）
const String _disclaimer = '''1. 本 App 为个人开发的非官方工具，与南通大学及教务系统官方无关。
2. 教务系统接口可能随学校升级而变更，可能导致部分功能暂时不可用，更新会尽量及时跟进。
3. 课表、成绩、考试等信息以教务系统网页为准；App 内展示的周次/提醒时间仅供参考，因使用本 App 造成的漏课、误课等后果由使用者自行承担。
4. 请勿将本 App 用于任何违反学校规定的用途。''';

/// 本地数据说明的四条要点
const List<String> _localDataNotes = [
  '登录 Cookie 只保存在本机（系统安全存储），不上传任何服务器；解绑时立即删除。',
  '手工课、调课记录、学期/作息设置只存本机；可通过「我的 → 备份与恢复」导出备份码。',
  '课表会缓存一份在本机（只含课程名、教师、教室、上课周次，不含学号姓名）；'
      '启动时先显示缓存，超过 12 小时或手动同步才重新拉取。',
  '课表缓存随「解除绑定」或「清除本机全部数据」一起删除。',
];

/// 直接依赖的第三方组件（与 pubspec.yaml 的 dependencies 对应）
const List<({String name, String usage})> _openSourcePackages = [
  (name: 'flutter_inappwebview', usage: '内置浏览器，完成教务系统登录'),
  (name: 'device_calendar', usage: '把课表写进系统日历、生成上课提醒'),
  (name: 'flutter_secure_storage', usage: '用系统安全存储保存 Cookie 和本机数据'),
  (name: 'http', usage: '请求教务系统接口'),
  (name: 'timezone', usage: '换算日历提醒的本地时间'),
];

// ---------------------------------------------------------------------------
// 卡片
// ---------------------------------------------------------------------------

/// App 信息卡：图标占位 + 名称 / 一句话介绍 / 版本 / 数据来源
class _AppInfoCard extends StatelessWidget {
  const _AppInfoCard();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;
    final line = isDark ? AppColors.darkLine : AppColors.lightLine;

    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // 圆角图标占位：只用 Material 图标，不引图片资源（不新增 assets）
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.blue,
                  borderRadius: BorderRadius.circular(15),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.calendar_month,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kAppName,
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      kAppTagline,
                      style: TextStyle(fontSize: 11.5, height: 1.4, color: sub),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(height: 1, color: line),
          const SizedBox(height: 12),
          _InfoLine(label: '版本', value: kAppVersionLabel, ink: ink, sub: sub),
          const SizedBox(height: 7),
          _InfoLine(
            label: '数据来源',
            value: '南通大学教务系统（正方）',
            ink: ink,
            sub: sub,
          ),
        ],
      ),
    );
  }
}

/// 卡片里「字段名 → 值」的一行
class _InfoLine extends StatelessWidget {
  const _InfoLine({
    required this.label,
    required this.value,
    required this.ink,
    required this.sub,
  });

  final String label;
  final String value;
  final Color ink;
  final Color sub;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(label, style: TextStyle(fontSize: 12.5, color: sub)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
        ),
      ],
    );
  }
}

/// 可展开的纯文本卡片（隐私政策 / 免责声明共用）
class _ExpandableTextCard extends StatelessWidget {
  const _ExpandableTextCard({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return AppCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        // 去掉展开时 ExpansionTile 自带的上下分割线，跟 AppCard 的圆角卡片贴合
        shape: const Border(),
        collapsedShape: const Border(),
        // 透明背景：卡片底色由外层 AppCard 决定，深色/浅色都跟着主题走
        backgroundColor: Colors.transparent,
        collapsedBackgroundColor: Colors.transparent,
        tilePadding: const EdgeInsets.symmetric(horizontal: 14),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        // 正文撑满卡片宽度：ExpansionTile 默认会把内容居中收缩，
        // 长段落会看起来左右缩进不一致
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        iconColor: sub,
        collapsedIconColor: sub,
        title: Text(
          title,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: ink,
          ),
        ),
        subtitle: Text(
          '点开查看全文',
          style: TextStyle(fontSize: 11, color: sub),
        ),
        children: [
          Text(
            body,
            style: TextStyle(fontSize: 12, height: 1.8, color: sub),
          ),
        ],
      ),
    );
  }
}

/// 本地数据说明卡
class _LocalDataCard extends StatelessWidget {
  const _LocalDataCard();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '本地数据说明',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: 8),
          for (final note in _localDataNotes)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '· $note',
                style: TextStyle(fontSize: 11.5, height: 1.65, color: sub),
              ),
            ),
        ],
      ),
    );
  }
}

/// 开源组件卡
class _OpenSourceCard extends StatelessWidget {
  const _OpenSourceCard();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = isDark ? AppColors.darkInk : AppColors.lightInk;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '开源组件',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: 8),
          for (final package in _openSourcePackages)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: package.name,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                    TextSpan(
                      text: '　${package.usage}',
                      style: TextStyle(fontSize: 11.5, color: sub),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 5),
          Text(
            '以上组件遵循各自开源协议',
            style: TextStyle(fontSize: 10.5, color: sub),
          ),
        ],
      ),
    );
  }
}

/// 危险操作卡：「清除本机全部数据」（二次确认后执行）
///
/// 单独做成 StatefulWidget 只为一件事：清理期间禁止重复点击，避免
/// 点两下把已经 pop 掉的路由再 pop 一次（那会退到 App 根页面）。
class _ClearAllDataCard extends StatefulWidget {
  const _ClearAllDataCard();

  @override
  State<_ClearAllDataCard> createState() => _ClearAllDataCardState();
}

class _ClearAllDataCardState extends State<_ClearAllDataCard> {
  bool _clearing = false;

  Future<void> _confirmAndClear() async {
    if (_clearing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除本机全部数据？'),
        content: const Text(
          '会删除本机保存的登录 Cookie、课表缓存、手工课、调课记录、学期/作息设置，'
          '并解除绑定。此操作不可撤销，建议先在「备份与恢复」里导出备份码。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清除', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _clearing = true);
    try {
      await _clearAllLocalData();
    } catch (_) {
      if (!mounted) return;
      setState(() => _clearing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('清除失败，请稍后重试')),
      );
      return;
    }
    if (!mounted) return;

    // 先取到根 ScaffoldMessenger / Navigator，再 pop：SnackBar 挂在 App 级
    // messenger 上，回到「我的」页后还能看到提示。
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _clearing = false);
    navigator.pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('已清除本机数据，请重新登录')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sub = isDark ? AppColors.darkSub : AppColors.lightSub;

    return AppCard(
      onTap: _clearing ? null : _confirmAndClear,
      child: Column(
        children: [
          Text(
            _clearing ? '正在清除…' : '清除本机全部数据',
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: AppColors.red,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '删除登录 Cookie、课表缓存、手工课、调课记录和学期/作息设置，不可撤销',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: sub),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 清理逻辑
// ---------------------------------------------------------------------------

/// 清空本机全部数据：登录会话、课表缓存、手工课表、学期/作息设置。
///
/// 注意 [CourseRepository.unbind] 的语义是「解除绑定」而不是「恢复出厂」：
/// 它只清会话 / 远端课表 / 课表缓存 / 学生信息 / 成绩考试内存缓存，会**保留**手工课
/// （custom）、隐藏记录（hiddenIds）和本周调课记录（weeklySkips）。
/// 因此这里再用公开的 [CourseRepository.importLocalBackup] 导入一份空备份，
/// 把这三类本机数据覆盖成空并写回 SecureStorage——不用碰 lib/data 的私有字段。
Future<void> _clearAllLocalData() async {
  final repo = CourseRepository.instance;

  // 1. 解绑：关掉桥接用的隐藏 WebView；清 Cookie/学年学期快照（SessionStore）；
  //    清远端课表、学生信息、最后同步时间和成绩/考试的内存缓存，并清课表缓存。
  await repo.unbind();

  // 2. 再显式清一次课表缓存：unbind 内部已经清过，这里保证「清除全部数据」的语义
  //    不依赖解绑的实现细节（以后解绑语义调整也不会留下课表缓存）。
  await repo.clearTimetableCache();

  // 3. 清掉 unbind 特意保留的本机手工数据（空 JSON 解析出来就是空状态）。
  await repo.importLocalBackup(const <String, dynamic>{});

  // 4. 本机已经没有任何课程，把「日历待重写」标记一并复位，
  //    否则「系统日历提醒」页会挂着一条假的「课表有变动」提示。
  await repo.markCalendarSynced();

  // 5. 学期名称 / 开学日期 / 总周数 / 人工周次校正 / 12 节次作息全部恢复默认。
  await ScheduleSettings.instance.resetToDefault();
}
