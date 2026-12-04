# iOS 适配说明（M12）

> 现状：`ios/` 工程目录已经生成并配置好，但**没有在 macOS 上编译/运行过**（当前开发机是 Windows，iOS 只能准备、不能构建）。
> 第一次在 Mac 上跑时，请按本文第 1 节操作并顺手验证第 4 节的清单。

## 0. 这次做了什么

Windows 沙箱里 `flutter create` 会卡死，所以 `ios/` 是**用 Flutter SDK 自带的 iOS 模板手动渲染**出来的（`tools/generate_ios_from_template.ps1`，与 `flutter create` 用的是同一套模板），等价于：

```bash
flutter create --platforms=ios .
```

生成后逐项配置：

| 项 | 值 |
|---|---|
| Bundle Identifier | `cn.tongda.ntuAssistant`（含 RunnerTests 的 `.RunnerTests`） |
| 显示名称 | 通大课表（`CFBundleDisplayName`） |
| 部署目标 | iOS 15.0（Flutter 3.50 模板默认，与插件要求一致） |
| 依赖管理 | CocoaPods（`ios/Podfile` 已固定 `platform :ios, '15.0'`） |
| 日历权限 | `NSCalendarsUsageDescription`、`NSCalendarsFullAccessUsageDescription`、`NSCalendarsWriteOnlyAccessUsageDescription` |
| 网络 | `NSAppTransportSecurity` 只对 `ntu.edu.cn` 子域放行明文 HTTP（统一身份认证 `http://authserver.ntu.edu.cn` 需要），其它域名仍强制 HTTPS |
| 本地化 | `CFBundleLocalizations = [zh-Hans, en]`（系统权限弹窗显示中文） |
| 出口合规 | `ITSAppUsesNonExemptEncryption = false`（App Store 上传免问答） |
| 签名 | 未写 `DEVELOPMENT_TEAM`（在 Xcode 里选自己的 Team） |

## 1. 在 Mac 上第一次构建

```bash
# 1) 准备环境（已装可跳过）
xcode-select --install
sudo gem install cocoapods

# 2) 拉依赖
cd ntu_assistant
flutter pub get
cd ios && pod install && cd ..

# 3) 跑真机（iPhone 需要先在 Xcode 里登录 Apple ID / 设置 Team）
open ios/Runner.xcworkspace     # 在 Xcode 里 Runner → Signing & Capabilities → Team 选自己的账号
flutter run -d <设备ID>
```

> 注意用 `Runner.xcworkspace`，不要用 `Runner.xcodeproj`（Pods 是通过 workspace 集成的）。

## 2. 代码层兼容性（已检查）

- `lib/` 里没有 Android 专有代码：没有任何 `Platform.isAndroid` / `MethodChannel` 自研通道（导出功能已删除，`MainActivity.kt` 已还原为空壳）；
- 平台差异全部走 `kIsWeb` 判断（Web 预览用 stub），iOS 与 Android 走同一套 io 实现；
- 日历：`device_calendar` 的 `hasPermissions/requestPermissions` 在 iOS 上会弹系统授权，权限文案已在 Info.plist 声明；
- 登录：`flutter_inappwebview` 的 WKWebView 方案，与 Android 同一份代码；
- 网络传输层：Android 的 `network_security_config.xml` 是 Android 专有，iOS 对应的 ATS 例外已在 Info.plist 配好（只放行 ntu.edu.cn）；
- 安全存储：`flutter_secure_storage` 在 iOS 用 Keychain，无需额外配置；
- 时区：`timezone` 是纯 Dart，iOS 正常。

## 3. iOS 与 Android 的行为差异（预期内）

| 场景 | 差异 |
|---|---|
| 卸载重装 | iOS 的 Keychain **不会随卸载清除**，重装后 Cookie/设置可能还在（Android 会清）。要清干净用「我的 → 关于与隐私 → 清除本机全部数据」 |
| 后台刷新 | iOS 后台限制更严，「跨天回前台刷新」依赖 App 回到前台触发，长时间不打开不会自动刷新（iOS 没有 Android 那种定时器保活） |
| 系统日历 | 首次写入会弹「允许访问日历」，拒绝后需要去系统设置里手动开启 |
| WebView Cookie | WKWebView 的 Cookie 存储与 App 生命周期相关；登录后重启 App 时桥接传输层会用 SecureStorage 里的 Cookie 回填 |
| 返回手势 | iOS 侧滑返回，弹层/页面都基于 Material，行为一致 |

## 4. 首次在 Mac 上验证清单

1. `flutter analyze` / `flutter test` 在 macOS 上应同样通过（本次只加了平台目录，Dart 代码零改动）；
2. 登录：内嵌 WebView 能打开 `authserver.ntu.edu.cn`（验证 ATS 例外生效，不是只白屏）；
3. 同步课表 → 课表页/日视图/搜索正常；
4. 「我的 → 系统日历提醒」写入 → 首次弹日历授权 → 日历 App 里能看到事件；
5. 空教室、学习（成绩/考试空态）、校园事务（校历/外链 WebView）各点一遍；
6. 杀掉 App 重开：登录态还在（Keychain），课表自动恢复；
7. 深色模式、字体放大到 1.3x 检查课表表头不溢出。

## 5. 还没做的（上架前要补）

- **应用图标**：`ios/Runner/Assets.xcassets/AppIcon.appiconset/` 目前是 Flutter 默认图标，需替换；
- **启动图**：`LaunchImage.imageset` 默认 Flutter 图；
- **App Store 材料**：截图（6.7"/6.1"）、隐私政策 URL（需要把关于页的隐私政策发布成网页）、支持 URL、App 隐私信息（App Store Connect 的 Privacy 问卷填「不收集数据」）；
- **签名**：Developer Program 账号 + Team ID（填进 Xcode 即可，不改代码）。

## 6. 鸿蒙（M13）

未开始。Flutter 官方不支持鸿蒙，需要 Flutter-OH 分支 + 把 `flutter_inappwebview` / `device_calendar` / `flutter_secure_storage` 换成鸿蒙实现或自研原生化（WebView 可用 ArkWeb、日历用鸿蒙 CalendarKit）。工作量大，建议等 Android/iOS 稳定后再评估。
