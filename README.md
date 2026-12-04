# 通大课表 · ntu_assistant

南通大学学生课表 App（**非官方个人项目**）。Flutter 写的 Android 优先应用：自己登录教务系统后同步课表，支持周/日视图、补调课、空教室、成绩考试、系统日历提醒。

> 与南通大学及教务系统厂商无关，仅作个人学习与自用。

<p align="center">
  <img src="screenshots/app_icon.png" width="110" alt="app icon">
</p>

## 功能

- **登录**：内嵌 WebView 打开学校统一身份认证，用户自己输账号密码；App 只保存会话 Cookie（系统加密存储），不保存密码
- **课表**：周视图（翻周/单双周/撞课分道）、日视图（一天一页）、课表缓存（启动秒开，超 12 小时或手动同步才刷新）
- **编辑**：点空白补课、删课（可撤销）、长按「本周调课」（只影响当周）、按课程/教师/教室搜索
- **提醒**：课表写入手机系统日历，上课前提醒；每节作息时间可自定义
- **空教室**：校区/周次/星期/节次查询，自动过滤不可借用，教学楼筛选
- **学习**：成绩 / 考试查询，成绩统计（加权绩点、已获学分、分数分布）
- **校园事务**：校历、教务处通知与常用入口、请假说明
- **我的**：学期设置、上课时间、日历同步、备份恢复、关于与隐私、清除本机数据

## 截图

<p align="center">
  <img src="screenshots/timetable-week.jpg" width="225" alt="课表周视图">
  <img src="screenshots/empty-room.jpg" width="225" alt="空教室查询">
</p>
<p align="center">
  <img src="screenshots/campus.jpg" width="225" alt="校园事务">
  <img src="screenshots/profile.jpg" width="225" alt="我的">
</p>

## 快速开始

前置：Flutter 3.50.1+、JDK 21、Android SDK（含 NDK）。

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

> Flutter 3.50 强制 Gradle ≥ 9.3.1 / AGP 9，三个插件的旧版本不兼容，
> 已打补丁放在 `third_party/` 并通过 `pubspec.yaml` 的 `dependency_overrides` 引用；
> JDK 需 21（`flutter config --jdk-dir <jdk-21>`）。Web 预览 `flutter run -d chrome` 只能看 UI。

iOS：`ios/` 工程已生成（Bundle ID、iOS 15.0、日历权限、明文登录 ATS 例外），
在 macOS 上 `flutter pub get && cd ios && pod install` 后用 `Runner.xcworkspace` 打开。

## 项目结构

```
lib/           App 源码（app / data / schools / features / shared）
android/       Android 工程（图标、manifest、gradle）
ios/           iOS 工程
web/           Web 预览
third_party/   打了 AGP 9 补丁的三个插件
test/          单元测试 / 冒烟测试
```

## 隐私

没有自建服务器，不上传任何数据；密码不接触、不保存；课表缓存只含课程信息（不含学号/姓名）。
完整说明见 [PRIVACY.md](PRIVACY.md)。

## 免责声明

1. 个人开发的非官方工具，与南通大学及教务系统厂商无关；
2. 教务系统接口可能随学校升级变化，不保证长期可用；
3. 本仓库**不提供**真实接口地址/参数/抓包信息；
4. 课表成绩以教务系统网页为准，因使用造成的漏课、误课等后果由使用者自行承担。

## License

[MIT](LICENSE)
