# 通大课表 · ntu_assistant

南通大学学生课表 App（**非官方个人项目**）。用 Flutter 写的 Android 优先应用：自己登录教务系统后同步课表，支持周/日视图、手动补调课、空教室查询、成绩考试、系统日历提醒。

> 本项目与南通大学及教务系统厂商无关，仅作个人学习与自用。请勿用于任何违反学校规定的用途。

<p align="center">
  <img src="docs/screenshots/app_icon.png" width="120" alt="app icon">
</p>

## 功能

| 模块 | 能做什么 |
|---|---|
| 登录 | 内嵌 WebView 打开学校统一身份认证，**用户自己输账号密码**，App 只保存会话 Cookie（系统加密存储），不保存密码 |
| 课表 | 周视图（左右翻周、单双周、撞课分道）、日视图（一天一页滑动）、按当前时间自动定位本周/今天 |
| 课表编辑 | 点空白格子补课、删除课程（同步课可撤销）、长按「本周调课」（只影响当周，不改教务数据）、按课程名/教师/教室搜索 |
| 课表缓存 | 启动先显示上次同步的课表（零网络），超过 12 小时或手动同步才刷新 |
| 上课提醒 | 把课表写进**手机系统日历**（含课前提醒），不依赖 App 后台保活；可自定义每节作息时间 |
| 空教室 | 按校区/周次/星期/节次查询，自动过滤不可借用教室，支持教学楼层筛选 |
| 学习 | 成绩 / 考试查询，成绩统计（加权绩点、已获学分、分数段分布）、学期筛选 |
| 校园事务 | 校历（按学期设置生成）、教务处通知与常用系统入口（内嵌网页）、请假说明 |
| 我的 | 学期设置（开学日期/总周数/周次校正）、上课时间、日历同步、备份与恢复（剪贴板备份码）、关于与隐私、清除本机数据 |
| 其他 | 深浅色模式、跨天自动刷新、会话过期引导重新登录、全局错误友好提示 |

## 截图

<p align="center">
  <img src="docs/screenshots/timetable-week.jpg" width="230" alt="课表周视图">
  <img src="docs/screenshots/empty-room.jpg" width="230" alt="空教室查询">
</p>
<p align="center">
  <img src="docs/screenshots/campus.jpg" width="230" alt="校园事务">
  <img src="docs/screenshots/profile.jpg" width="230" alt="我的">
</p>

## 技术栈

- Flutter 3.50.1 / Dart 3.14，Material 3
- 登录：`flutter_inappwebview`（WebView 内手动登录 → 取 Cookie）
- 网络：`http`；部分学校网关会拦截 Dart 客户端，项目内置 **WebView 桥接传输层**（在已登录的隐藏 WebView 里用 `fetch` 调接口）作为兜底
- 本地存储：`flutter_secure_storage`（Cookie / 设置 / 备份数据）
- 日历：`device_calendar` + `timezone`
- 依赖补丁：`third_party/` 下三个插件打了 AGP 9 兼容补丁（见下）

## 快速开始

前置：Flutter 3.50.1+、JDK 21、Android SDK（含 NDK）。

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
# 或直接跑真机（需开启 USB 调试）
flutter run -d <device-id>
```

### 构建注意（重要）

Flutter 3.50 强制 Gradle ≥ 9.3.1 / AGP 9，而 `flutter_inappwebview_android`、`device_calendar`、`flutter_secure_storage` 的旧版用了 AGP 9 已删除的 DSL。因此：

- 三个插件被拷到 `third_party/` 并打了补丁，`pubspec.yaml` 用 `dependency_overrides` 引用；
- JDK 必须 21（`flutter config --jdk-dir <jdk-21>`）；
- 详细踩坑记录见 [docs/Android构建踩坑记录.md](docs/Android构建踩坑记录.md)。

### Web 预览

`flutter run -d chrome` 可以看界面，但 Web 端不支持登录（条件导入 stub）、写日历等原生能力。

### iOS

`ios/` 工程已生成并配置好（Bundle ID、iOS 15.0、日历权限、明文登录的 ATS 例外），
需要在 macOS 上 `flutter pub get && cd ios && pod install` 后用 `Runner.xcworkspace` 打开。
详见 [docs/iOS适配说明.md](docs/iOS适配说明.md)。

## 项目结构

```
lib/
├─ app/            外壳（底部 Tab）、主题、跨天日期通知
├─ data/           数据层：仓库、本地存储、学期/作息设置、备份、课表缓存
├─ schools/ntu/    学校适配：正方接口客户端、周次解析、模型、WebView 桥接传输
├─ features/       页面：课表 / 空教室 / 学习 / 校园事务 / 我的 / 登录 / 设置
└─ shared/         跨页面小组件（会话过期引导等）
third_party/       打了 AGP 9 补丁的三个插件
docs/              接口字段说明（脱敏）、构建踩坑、环境安装、iOS 适配、开发计划
tools/             图标生成脚本、iOS 工程生成脚本
test/              周次解析 / 成绩统计 / 冒烟测试
```

## 隐私

- **没有自建服务器**，不上传任何数据；
- 密码不接触、不保存，只在本机保存会话 Cookie（系统加密存储）；
- 课表缓存只含课程字段（不含学号/姓名），解绑或清除数据即删除；
- 完整说明见 [PRIVACY.md](PRIVACY.md)。

## 免责声明

1. 本项目为个人开发的非官方工具，与南通大学及教务系统厂商无关；
2. 教务系统接口可能随学校升级而变化，项目不保证长期可用；
3. 本项目**不提供**真实接口地址、参数、功能号等抓包信息，仓库内的字段说明均为脱敏后的结构描述；
4. 课表/成绩等信息以教务系统网页为准，因使用本项目造成的漏课、误课等后果由使用者自行承担；
5. 如相关方认为本项目侵犯其权益，请联系删除。

## Roadmap

- [x] 登录 / 课表 / 空教室 / 学习 / 校园事务 / 设置
- [x] 日历提醒、课表缓存、备份恢复、调课、搜索、日视图
- [x] iOS 工程与配置（待 macOS 上验证）
- [ ] 应用截图与商店素材
- [ ] 鸿蒙适配（评估中）
- [ ] 请假（依赖「今日校园」，暂缓）

## 开发文档

- [接口字段说明（脱敏）](docs/api/ntu.md)
- [Android 构建踩坑记录](docs/Android构建踩坑记录.md)
- [环境安装指南](docs/环境安装指南.md)
- [iOS 适配说明](docs/iOS适配说明.md)
- [开发计划](docs/开发计划.md)

## License

[MIT](LICENSE)
