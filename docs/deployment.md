# 家谱（jiapu-app）部署与构建文档

本文档说明 `jiapu-app`（Android 客户端）的开发环境搭建、正式签名配置、本地构建打包、对接 `jygyt_web` 一键发布、旧版调试包迁移以及 CI 门禁维护流程。

---

## 1. 环境要求

| 组件 | 推荐版本 / 路径约定 | 用途 |
| --- | --- | --- |
| Flutter SDK | `>=3.5.0`（本机默认 `C:\opt\flutter`） | Dart 编译、测试与 Android 打包 |
| JDK | OpenJDK 17（本机默认 `C:\opt\jdk`） | Gradle / Kotlin / `keytool` |
| Android SDK | `compileSdk` 36，含 `build-tools/36.0.0/aapt.exe`（默认 `C:\opt\android-sdk`） | Android 编译与 APK 元数据核验 |
| PowerShell | Windows PowerShell 5.1+ | 执行 `build-android.ps1` |
| SQLite 原生库 | Windows `winsqlite3.dll` / Linux `libsqlite3-dev` | `sqflite_common_ffi` 本地单元测试 |

> **国内网络镜像与 Gradle 缓存**：[build-android.ps1](../build-android.ps1) 自动设置 `PUB_HOSTED_URL=https://pub.flutter-io.cn`、`FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn` 与项目内 `GRADLE_USER_HOME=.gradle-cache`。若首次构建在拉取 `gradle-9.5.0-all.zip` 时网络缓慢，可将本机 `%USERPROFILE%\.gradle\wrapper\dists\gradle-9.5.0-all` 中已下载好的完整目录复制到 `.gradle-cache\wrapper\dists\gradle-9.5.0-all\` 复用。

---

## 2. 拉取依赖与本地验证

```powershell
# 1. 拉取依赖（包含 assets/screenshots 与功能说明资源）
flutter pub get

# 2. 静态分析门禁（与 CI 保持一致，要求 0 error、0 warning）
flutter analyze --no-fatal-infos

# 3. 运行全部单元与组件测试
flutter test --no-pub
```

如需在界面改版后重新生成内嵌在应用帮助与文档中的系统截图：

```powershell
flutter test --no-pub tool/generate_screenshots_test.dart
```

---

## 3. 正式签名配置（一次性，严禁入库）

[android/app/build.gradle.kts](../android/app/build.gradle.kts) 对 `release` 构建强制开启正式签名校验：未配置有效签名时 Gradle 直接中止构建，**绝不静默回退到 debug 签名**。

### 3.1 生成正式 Keystore

```powershell
keytool -genkeypair -keystore android/app/jiapu-release.jks `
  -storetype PKCS12 -alias jiapu -keyalg RSA -keysize 2048 -validity 36500
```

### 3.2 填写签名配置文件

复制模板 [android/key.properties.example](../android/key.properties.example) 为 `android/key.properties`（已被 `.gitignore` 忽略）：

```properties
storeFile=app/jiapu-release.jks
storePassword=<你的 keystore 密码>
keyAlias=jiapu
keyPassword=<你的 key 密码>
```

也支持在 CI / 环境变量中覆盖（优先级高于 `key.properties`）：
- `JIAPU_KEYSTORE_PATH`
- `JIAPU_KEYSTORE_PASSWORD`
- `JIAPU_KEY_ALIAS`
- `JIAPU_KEY_PASSWORD`

> **安全红线**：`android/app/jiapu-release.jks` 与 `android/key.properties` 严禁提交到 Git，必须离线异地备份。丢失 keystore 将导致已安装正式版的手机无法原地覆盖升级。

---

## 4. 本地构建与 R8 混淆校验

构建统一使用根目录脚本 [build-android.ps1](../build-android.ps1)。脚本会自动执行：
1. `flutter pub get` → `flutter test --no-pub`（可传 `-SkipTests` 跳过）
2. 读取 `pubspec.yaml` 中的 `version: <versionName>+<versionCode>` 并同步至 `android/local.properties`
3. 编译 APK 并注入 `UPDATE_BASE_URL` / `UPDATE_APP_SLUG` / `ALLOW_HTTP_UPDATE`
4. 使用 `aapt.exe dump badging` 强校验包名 `cn.jiapu.jiapu`、`versionName` 与 `versionCode`
5. 复制至 `release/jiapu-<version>-<mode>.apk` 并核对 SHA-256 一致性

### 4.1 常用构建命令

```powershell
# 1. 本地调试包（无需正式 keystore，产物位于 release/jiapu-<version>-debug.apk）
.\build-android.ps1 -Mode debug

# 2. 本地正式包（启用 R8 混淆与资源裁剪，产物位于 release/jiapu-<version>-release.apk）
.\build-android.ps1

# 3. 正式包联调 HTTP 更新服务（非 HTTPS 地址必须显式开启 -AllowHttpUpdate）
.\build-android.ps1 -AllowHttpUpdate
```

### 4.2 R8 代码混淆与资源裁剪

`release` 构建在 [android/app/build.gradle.kts](../android/app/build.gradle.kts) 中启用了 `isMinifyEnabled = true` 与 `isShrinkResources = true`，规则文件位于 [android/app/proguard-rules.pro](../android/app/proguard-rules.pro)，已显式保留：
- `cn.jiapu.jiapu.**`（`MainActivity`、`Memorial` 广播接收器等原生入口）
- Flutter 插件桥接、`FileProvider`、`BiometricPrompt`、`sqflite`、`file_picker`
- Google ML Kit 中文 OCR（`com.google.mlkit.**`）
- `-dontwarn com.google.android.play.core.**`（忽略 Flutter 未使用的 Play Store 延迟组件桩类）

实测启用 R8 后，通用包体积可由 Debug 包约 211 MB 缩减至 Release 包约 92.5 MB。

---

## 5. 对接 `jygyt_web` 一键发布

### 5.1 本机发布环境配置

复制 [.env.publish.example](../.env.publish.example) 为 `.env.publish`（已被 `.gitignore` 忽略，严禁提交）：

```env
JIAPU_UPDATE_BASE_URL=https://your-update-domain.example.com
JIAPU_UPDATE_APP_SLUG=jiapu
JIAPU_PUBLISH_URL=
JIAPU_PUBLISH_TOKEN=<由 jygyt_web 后台签发的 jyg_pub_... 令牌>
```

> 若当前使用内网/测试 HTTP 地址（如 `http://222.30.195.143:8080`），发布命令需显式附加 `-AllowHttpUpdate`；面向公网正式分发强烈建议前置 Nginx TLS（HTTPS）并去掉 `-AllowHttpUpdate`。

### 5.2 标准发版流程

1. 修改 [pubspec.yaml](../pubspec.yaml) 中的 `version`（例如从 `5.0.0+50` 递增到 `5.1.0+51`；同一通道下服务端拒绝重复 `versionCode`）。
2. 将本次更新日志保存为 UTF-8 文本文件（避免 Windows PowerShell 5.1 命令行编码问题）。
3. 先推至 `beta` 通道验证：

```powershell
.\build-android.ps1 -Publish -Channel beta -ChangelogFile .\changelog.txt
# 若服务端为 HTTP 联调地址，额外加上 -AllowHttpUpdate
```

4. 脚本上传后会强制比对服务端返回的 `sha256` 与本地 APK 一致，并输出 `Release ID`、版本与后台地址。
5. 真机验证无误后，在 `jygyt_web` 管理后台将对应 `beta` 记录一键「晋升为正式版」，或显式发布至 `stable`：

```powershell
.\build-android.ps1 -Publish -Channel stable -UpdateEnabled $true -ChangelogFile .\changelog.txt
```

### 5.3 `build-android.ps1` 参数速查

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-Mode` | `release` | `release` 或 `debug`；`-Publish` 仅允许 `release` |
| `-Publish` | 关闭 | 构建校验完成后自动上传至 `jygyt_web` |
| `-Channel` | `beta` | 发布通道：`beta` 或 `stable` |
| `-UpdateEnabled` | 跟随服务端默认 | 显式控制发布后是否立即开启端内推送（`$true`/`$false`） |
| `-ForceUpdate` | 关闭 | 标记该版本为强制更新 |
| `-MinSupportedCode` | 空 | 最低兼容构建号，低于此值的旧版触发强制更新 |
| `-Changelog` / `-ChangelogFile` | 空 | 更新日志字符串或 UTF-8 文件路径（二选一） |
| `-UpdateBaseUrl` / `-AppSlug` | 读 `.env.publish` | 覆盖注入客户端的更新源地址和软件标识 |
| `-AllowHttpUpdate` | 关闭 | 允许 `http://` 地址打包与发布（仅限联调/内网） |
| `-SkipTests` | 关闭 | 跳过 `flutter test`（不建议在正式发布时使用） |

---

## 6. 本机一键上传至 GitHub Releases（私钥不出本机）

正式签名密钥仅保留在本机，不上传到 GitHub Secrets。使用根目录脚本 [publish-github-release.ps1](../publish-github-release.ps1)（原生 Windows PowerShell 5.1 即可运行，无需安装 `gh` CLI）即可将本机已签名的 Release APK 与 `.sha256` 校验文件一键发布到 GitHub Releases。完整分步 SOP、双端协同发版流程与故障排查请参见独立文档 **[GitHub Releases 发版操作指南](./github-release.md)**。

### 6.1 配置 GitHub Token（一次性）

1. 打开 GitHub：**Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**。
2. **Repository access** 仅选择当前仓库（如 `jygyt/jiapu-app`）。
3. **Repository permissions** 仅开启 **Contents: Read and write**。
4. 将生成的 Token 写入本机 `.env.publish`（已被 `.gitignore` 忽略，严禁提交）：

```env
JIAPU_GITHUB_TOKEN=github_pat_...
```

> 也可通过环境变量 `JIAPU_GITHUB_TOKEN` / `GITHUB_TOKEN` / `GH_TOKEN` 或命令行 `-Token` 传入（优先级高于 `.env.publish`）。

### 6.2 常用发布命令

```powershell
# 1. 预检（校验 APK 清单、正式签名、SHA-256 与 Tag 状态，不改动远端）
.\publish-github-release.ps1 -DryRun

# 2. 直接上传本机已打好的 release/jiapu-<version>-release.apk 并自动推送 v<version> 标签
.\publish-github-release.ps1

# 3. 附带 UTF-8 更新说明文件上传（自动附加 APK 体积、SHA-256 与签名证书指纹）
.\publish-github-release.ps1 -NotesFile .\changelog.txt

# 4. 重新构建正式包并直接发布到 GitHub Releases（一步完成）
.\publish-github-release.ps1 -Build -NotesFile .\changelog.txt

# 5. 先创建草稿或在已有 Release 上覆盖替换同名附件
.\publish-github-release.ps1 -Draft
.\publish-github-release.ps1 -Overwrite
```

### 6.3 脚本安全校验与参数速查

脚本会在上传前自动执行：
- 拒绝 `-debug.apk` 以及使用 `CN=Android Debug` 调试证书签名的安装包。
- 调用 `aapt.exe` 校验包名 `cn.jiapu.jiapu`、`versionName` 与 `versionCode`，调用 `apksigner.bat` 核验正式签名完整性。
- 生成标准 `sha256sum` 格式校验文件 `jiapu-<version>-release.apk.sha256` 一并上传，并在上传后校验 GitHub 返回的附件大小与摘要一致。

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-Build` | 关闭 | 先调用 `build-android.ps1 -Mode release` 重新构建再上传 |
| `-ApkPath` | `release/jiapu-<version>-release.apk` | 指定待上传的正式 Release APK 路径 |
| `-Tag` / `-Title` | `v<version>` | 自定义 Git 标签与 Release 标题 |
| `-Notes` / `-NotesFile` | 自动生成 | 发布说明字符串或 UTF-8 文件路径（二选一）；留空时启用 GitHub 自动生成变更列表 |
| `-Draft` / `-Prerelease` | 关闭 | 标记为草稿或预发布版本 |
| `-Overwrite` | 关闭 | 若同 Tag 的 Release 已有同名附件，先删旧附件再重新上传 |
| `-NoPushTag` | 关闭 | 跳过本地打标签与 `git push`（适合仅配合 `-Draft` 或远端已有 Tag） |
| `-AllowDirty` | 关闭 | 允许工作区有未提交修改时仍在 `HEAD` 上打标签 |
| `-DryRun` | 关闭 | 仅执行本地校验并打印计划操作，不改 Git 也不请求 GitHub |

---

## 7. 迁移、回滚与 CI 门禁

### 7.1 从旧 Debug 包一次性迁移到正式 Release 包

由于调试签名与正式签名不同，Android 禁止直接覆盖安装：
1. 在旧版 Debug 应用导出完整备份（`.jiapu` 加密备份或 `.json` 备份）到外部目录。
2. 卸载旧版 Debug 应用。
3. 安装首个正式签名 Release 包并导入备份。
4. 此后所有同 keystore 签名的 Release 版本均可原地无损覆盖升级。

### 7.2 线上发布紧急回滚

- **暂停推送**：在 `jygyt_web` 后台将异常版本的 `updateEnabled` 关闭（或设为隐藏 `isVisible = false`），客户端下次 `check-update` 会立即回落至上一个可用版本。
- **修复覆盖**：Android 不允许同包名降级安装，如异常版本已被装机，应递增 `versionCode` 构建修复包并发布（必要时开启 `forceUpdate`）。

### 7.3 持续集成（GitHub Actions）

[.github/workflows/ci.yml](../.github/workflows/ci.yml) 在每次推送 `main` 分支和发起 PR 时自动运行：
1. `analyze-and-test`：安装 `libsqlite3-dev` → `flutter pub get` → `flutter analyze --no-fatal-infos` → `flutter test --no-pub`
2. `android-build-check`：JDK 17 + Flutter 环境执行 `flutter build apk --debug` 验证 Android 原生代码与资源编译。

真机上线前的完整手工验收项请参见 [docs/release-checklist.md](./release-checklist.md)。
