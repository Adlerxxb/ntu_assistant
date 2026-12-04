# Android 构建踩坑记录（Flutter 3.50 / AGP 9 / 2026-12）

> 目标：`flutter build apk --debug` 成功，产出 `build\app\outputs\flutter-apk\app-debug.apk`。
> 本文记录本机（Windows 11、Flutter 3.50.1、Dart 3.14）从零到构建成功的完整依赖链与每个坑的修法。

## 最终可用的工具链组合

| 组件 | 版本 | 说明 |
|---|---|---|
| Flutter | 3.50.1 stable | `<flutter-sdk>` |
| Dart | 3.14.0 | 随 Flutter |
| Gradle | **9.5.0** | Flutter 3.50 **强制要求 ≥ 9.3.1**，不能降 |
| AGP | **9.3.1** | 模板默认 |
| Kotlin (KGP) | **2.4.20** | 模板默认 |
| JDK | **21**（`<jdk-21>`） | 用 `flutter config --jdk-dir` 指定；Android Studio 自带的 JBR 是 25，Gradle 8/部分 AGP 不认 |
| Android SDK | platform 36 / build-tools | AGP 9 需要 |
| NDK | 28.2.13676358 | Flutter 3.50 强制要求，AGP 会自动下载安装（约 2.5 GB） |
| CMake | 3.22.1 | AGP/NDK 配套，自动装 |

## 坑 1：NDK 缺失 → 构建在 configure 阶段失败

现象：

```
A problem occurred configuring project ':app'.
> Android sdkmanager did not install NDK 28.2.13676358 into <android-sdk>.
```

原因（Flutter 源码 `FlutterPluginUtils.forceNdkDownload`）：Flutter 3.50 会对**所有** Flutter App 项目强制触发 NDK 下载；AGP 9.3 的默认 `ndkVersion = 28.2.13676358`。机器上没装 → 它调用新版 sdkmanager 自动装，而 2026 版 sdkmanager 是个废弃 shim，把 `ndk;28.2.13676358` 拆成两个包名 → `Package ndk not found`。

修法（二选一）：
- Android Studio → SDK Manager → Show Package Details → 勾 NDK `28.2.13676358`（或任意版本），然后在 `android/app/build.gradle.kts` 显式写 `ndkVersion = "<已装版本>"`；
- 或者让它自己装：**把 Gradle 升到 9.x 后，AGP 会通过自己的 SDK 下载器装**（本项目最后就是这样自动装上的）。

> 注意：`android/app/build.gradle.kts` 里现在写的是 `ndkVersion = "30.0.16248370"`（当时只装了 30）。如果之后删掉 NDK 30，要么改回 28.2，要么删掉这行让 AGP 用默认。

## 坑 2：Gradle 8.11.1 下载超时 + Java 25 不兼容

- `services.gradle.org` 国内经常连不上 → 把 `gradle-wrapper.properties` 的 `distributionUrl` 换成镜像：
  - 华为云：`https://repo.huaweicloud.com/gradle/gradle-9.5.0-all.zip`
  - 腾讯云：`https://mirrors.cloud.tencent.com/gradle/gradle-9.5.0-all.zip`
- Flutter 默认用 Android Studio 的 JBR（本机是 Java 25），Gradle 8.x 不支持 → 切 JDK 21：
  ```
  flutter config --jdk-dir "<jdk-21>"
  ```

## 坑 3：Flutter 3.50 硬性要求 Gradle ≥ 9.3.1

试过把 Gradle/AGP 降到 8.x（为了让 2024 年的插件能编），Flutter 立刻报：

```
Your project's Gradle version (8.11.1) is lower than Flutter's minimum supported version of 9.3.1.
```

**结论：降级路线不可行**（除非加 `--android-skip-build-dependency-validation`，但那只是绕过检查，后面还会炸）。正确做法是保持 Gradle 9.5 + AGP 9.3，改插件。

## 坑 4：三个 2024 年的插件不兼容 AGP 9

`flutter_inappwebview 6.1.5`、`device_calendar 4.3.3`、`flutter_secure_storage 9.2.4` 的官方最新版都停留在 2024 年，用了 AGP 9 已删除的 DSL：

```
getDefaultProguardFile('proguard-android.txt') is no longer supported since it includes '-dontoptimize'
```

修法：把三个插件拷进工程 `third_party/`，改 `android/build.gradle` 适配 AGP 9，再用 `dependency_overrides` 引用：

| 插件 | 改动 |
|---|---|
| `flutter_inappwebview_android` | `proguard-android.txt` → `proguard-android-optimize.txt`；`lintOptions{}` → `lint{}`；`minSdkVersion` → `minSdk`；`compileSdk 36`；把 `android{}` 里非法的 `dependencies{}` 移到外面；删掉旧 `buildscript` |
| `device_calendar` | 删掉写死 AGP 4.1.3 / Kotlin 1.7.10 的 `buildscript`；`compileSdkVersion` → `compileSdk`；`lintOptions` → `lint`；`kotlinOptions{}` → `kotlin { compilerOptions { jvmTarget = JvmTarget.JVM_1_8 } }`；去掉旧 `kotlin-stdlib-jdk7` |
| `flutter_secure_storage` | 删掉写死 AGP 8.5.1 的 `buildscript`；旧 `minSdkVersion` → `minSdk`；`compileSdk 36` |

`pubspec.yaml`：

```yaml
dependency_overrides:
  flutter_inappwebview_android:
    path: third_party/flutter_inappwebview_android
  device_calendar:
    path: third_party/device_calendar
  flutter_secure_storage:
    path: third_party/flutter_secure_storage
```

> 插件官方后续如果发了 AGP 9 适配版，删掉 override + `third_party/` 目录、升级依赖即可。

## 坑 5：登录时 WebView 报 ERR_CLEARTEXT_NOT_PERMITTED

现象（真机登录时）：

```
网页无法打开
位于 http://authserver.ntu.edu.cn/authserver/login?service=https%3A%2F%2Ftdjw.ntu.edu.cn%2Fsso%2F...
net::ERR_CLEARTEXT_NOT_PERMITTED
```

原因：
- 通大的统一身份认证 `authserver.ntu.edu.cn` 是 **http 明文**部署；
- Android 9（API 28）起默认禁止明文流量，WebView 直接拒绝加载 → SSO 走不完 → 拿不到教务系统 Cookie。

修法：加网络安全配置，只对校内域名放行明文：

`android/app/src/main/res/xml/network_security_config.xml`

```xml
<network-security-config>
    <base-config cleartextTrafficPermitted="false" />
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="true">ntu.edu.cn</domain>
    </domain-config>
</network-security-config>
```

`AndroidManifest.xml` 的 `<application>` 上挂：

```xml
android:networkSecurityConfig="@xml/network_security_config"
```

## 已知遗留警告（不影响构建）```
WARNING: Your app uses the following plugins that apply Kotlin Gradle Plugin (KGP): device_calendar
Future versions of Flutter will fail to build if your app uses plugins that apply KGP.
```

`device_calendar` 自己 apply 了 `kotlin-android`，而 Flutter 正推 "Built-in Kotlin"。**当前能编，但未来 Flutter 版本可能拒绝**。届时处理：
1. 等 device_calendar 更新（不确定性高）；
2. 或改用自写平台通道（Android CalendarContract，约 100 行 Kotlin），把 device_calendar 彻底移除；
3. 或固定 Flutter 版本不升级。

另外 `注: 某些输入文件使用或覆盖了已过时的 API` 是插件里的旧 Java 代码，忽略。

## 复现步骤（新机器）

```powershell
# 1. Flutter + JDK + SDK
flutter config --jdk-dir "<jdk-21>"
flutter config --android-sdk "<android-sdk>"

# 2. 依赖
cd <project>
flutter pub get

# 3. 构建
flutter build apk --debug
# 首次会自动装 NDK 28.2 + CMake 3.22（约 2.5 GB），耗时 5–15 分钟
```

## 产物

```
build\app\outputs\flutter-apk\app-debug.apk
```

装到手机：

```powershell
flutter install                 # 已连手机时
# 或手动 adb install -r build\app\outputs\flutter-apk\app-debug.apk
```
