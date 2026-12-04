# 发布与 GitHub Release

本文说明如何把「通大课表」打成正式 release 包并发布到 GitHub Releases。

## 1. 改版本号

两处要同步改：

| 文件 | 内容 |
|---|---|
| `pubspec.yaml` | `version: 0.1.0+1`（`+1` 是 versionCode，每次发版必须 +1） |
| `lib/app/app_info.dart` | `kAppVersion` / `kAppBuildNumber`（关于页显示用） |

## 2. 生成签名 keystore（只做一次）

`keytool` 在 JDK 的 `bin` 目录里，通常没加到 PATH。用完整路径执行（按你的 JDK 安装位置改）：

```powershell
cd <repo>
& "C:\Program Files\Java\jdk-21.0.11\bin\keytool.exe" -genkeypair -v `
  -keystore android\release-keystore.jks -keyalg RSA -keysize 2048 `
  -validity 10000 -alias ntu_assistant
```

或者把 JDK 的 `bin` 加进 PATH 后直接用 `keytool`：

```powershell
$env:Path = "C:\Program Files\Java\jdk-21.0.11\bin;$env:Path"   # 只对当前窗口生效
```

交互过程：
1. 输入 **keystore 密码**（两次）；
2. 姓名/组织/城市等，可以随便填（只进证书信息，不影响使用）；
3. 确认 `y`。

> 密码和 jks 文件一定要备份：丢了就无法给已装用户升级（只能换包名重发）。
> 如果第 3 步提示「密钥密码是否与 keystore 密码相同」，直接回车就是相同——`key.properties` 里 `keyPassword` 填同一个密码即可。

## 3. 配置 android/key.properties

```powershell
cd android
copy key.properties.example key.properties
notepad key.properties
```

填：

```properties
storeFile=../release-keystore.jks
storePassword=你的密码
keyAlias=ntu_assistant
keyPassword=你的密码
```

> `android/key.properties`、`*.jks` 都已在 `.gitignore` 里，不会被提交。

## 4. 构建

```powershell
cd D:\DeepseekHarness_workspace\ntu_assistant
flutter clean
flutter pub get
flutter build apk --release            # 通用包：build\app\outputs\flutter-apk\app-release.apk
# 可选：按 ABI 拆分（体积更小）
flutter build apk --release --split-per-abi
# 可选：Google Play 用 AAB
flutter build appbundle --release
```

验证签名（可选，需要 Android SDK 的 build-tools）：

```powershell
& "$env:ANDROID_HOME\build-tools\<版本>\apksigner.bat" verify --print-certs build\app\outputs\flutter-apk\app-release.apk
```

## 5. 提交 + 打 tag

```powershell
git add -A
git commit -m "chore: release v0.1.0"
git tag -a v0.1.0 -m "v0.1.0"
git push origin main
git push origin v0.1.0
```

## 6. 发布 GitHub Release

### 方式 A：网页

1. 仓库 → Releases → Draft a new release；
2. Tag 选 `v0.1.0`（或新建）；
3. 标题 `v0.1.0`，说明可直接粘贴 `docs/release-notes-v0.1.0.md`；
4. 附件上传 `app-release.apk`（拆分包则把几个 ABI 都传上）；
5. 勾选「Set as the latest release」→ Publish。

### 方式 B：gh CLI

```powershell
gh release create v0.1.0 build\app\outputs\flutter-apk\app-release.apk `
  --title "v0.1.0" `
  --notes-file docs\release-notes-v0.1.0.md
```

## 7. 注意事项

- **签名一致性**：已装 debug 包的手机升级 release 包会提示「签名冲突」，先卸载再装；
- 小米/HyperOS 安装时可能提示「未知来源」，需手动允许；
- APK 不要提交进仓库，只放 Release 附件；
- 发布说明里建议附上：版本、更新内容、已知问题、安装方式（卸载旧版/允许未知来源）。
