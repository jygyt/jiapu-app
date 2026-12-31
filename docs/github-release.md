# 家谱（jiapu-app）GitHub Releases 发版操作指南

本文档说明如何在本机使用 [publish-github-release.ps1](../publish-github-release.ps1) 将正式签名后的 Android Release APK 与 SHA-256 校验文件一键发布到 GitHub Releases（**签名私钥全程留在本地，不上传到 GitHub 云端**）。

> 为什么不直接把 APK `git commit` 进仓库？
> 正式包体积约 90+ MB，且 `/release/` 已在 [.gitignore](../.gitignore) 中忽略。大二进制安装包应挂载在 **GitHub Releases** 附件中分发，避免仓库历史膨胀。

---

## 1. 发布整体流程

```mermaid
flowchart LR
    A["本地正式签名构建<br/>build-android.ps1"] --> B["本地预检与签名校验<br/>aapt + apksigner + SHA-256"]
    B --> C["生成 .apk.sha256<br/>并创建/推送 Git Tag"]
    C --> D["调用 GitHub Releases API<br/>创建或更新 Release"]
    D --> E["流式上传 APK 与 .sha256<br/>核对远端体积与摘要"]
```

- **运行环境**：Windows PowerShell 5.1+（系统自带，**无需安装 `gh` CLI**）。
- **默认产物**：`release/jiapu-<version>-release.apk` 与自动生成的 `release/jiapu-<version>-release.apk.sha256`。

---

## 2. 一次性前置准备

### 2.1 确认正式签名已就绪

正式发布包依赖本机签名文件 `android/key.properties` 与 `android/app/jiapu-release.jks`（均受 `.gitignore` 忽略，**严禁提交到仓库**）。如尚未生成，请先按 [部署文档 · 正式签名配置](./deployment.md#3-正式签名配置一次性严禁入库) 完成配置。

### 2.2 在 GitHub 创建最小权限 Token

1. 登录 GitHub，进入 **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**。
2. 填写 Token 名称（如 `jiapu-app-release`）与过期时间。
3. **Repository access** 选择 **Only select repositories**，仅勾选本仓库（`jygyt/jiapu-app`）。
4. 展开 **Permissions → Repository permissions**，仅将 **Contents** 设为 **Read and write**（其余权限保持默认 `No access`）。
5. 点击 **Generate token** 并立即复制生成的 `github_pat_...` 字符串。

### 2.3 写入本机 `.env.publish`

如果根目录还没有 `.env.publish`，先复制模板：

```powershell
Copy-Item .env.publish.example .env.publish
```

在 `.env.publish`（已被 `.gitignore` 忽略，**严禁提交**）中追加或填写：

```env
# GitHub Fine-grained PAT（仅需本仓库 Contents: Read and write）
JIAPU_GITHUB_TOKEN=github_pat_替换为你的真实令牌

# 可选：手动指定 owner/repo，留空时自动从 git remote origin 解析
JIAPU_GITHUB_REPO=
```

> **Token 读取优先级**（从高到低）：命令行 `-Token` > 环境变量 `JIAPU_GITHUB_TOKEN` / `GITHUB_TOKEN` / `GH_TOKEN` > `.env.publish`。

---

## 3. 首次上传本机已打好的正式包（如 `v5.0.0`）

若本机已通过 `.\build-android.ps1` 打好 `release/jiapu-5.0.0-release.apk`，按以下 5 步即可发布：

### 第 1 步：本地预检（不改动 Git 也不请求 GitHub）

```powershell
.\publish-github-release.ps1 -DryRun
```

确认输出以下关键信息且最后出现 `DRY-RUN OK`：
- `REPO`：目标仓库（例如 `jygyt/jiapu-app`）
- `TAG`：将创建的标签（例如 `v5.0.0`）
- `APK` / `SHA256` / `CERT`：APK 路径、文件 SHA-256 与正式签名证书指纹
- `Token status`：显示 `CONFIGURED`（若显示 `NOT SET`，请检查 `.env.publish`）

### 第 2 步：确保代码已提交并推送

为避免把正式标签打在未提交的临时改动上，默认情况下工作区有未提交修改时脚本会拦截。先提交并推送 `main`：

```powershell
git status -sb
git add .
git commit -m "chore(release): prepare v5.0.0 release"
git push
```

> 若确实需要跳过干净工作区校验，可显式附加 `-AllowDirty`，或通过 `-TargetCommitish <commit-sha>` 指定打标签的提交。

### 第 3 步：准备更新说明（可选，推荐 UTF-8 文件）

将本次发布说明保存为 UTF-8 文本文件（例如 `changelog.txt`），避免 Windows PowerShell 5.1 命令行中文编码问题。若省略 `-Notes` 与 `-NotesFile`，脚本会自动开启 GitHub 的 `generate_release_notes` 生成变更摘要，并在正文附带 APK 校验信息。

### 第 4 步：执行上传

**方式 A：先发草稿，网页核对后再点发布（推荐首次使用）**

```powershell
.\publish-github-release.ps1 -Draft -NotesFile .\changelog.txt
```

完成后打开脚本输出的 `Release URL`，检查正文与两个附件无误后点击 **Publish release**（或在本地运行 `.\publish-github-release.ps1 -Overwrite -Draft:$false` 转为正式发布）。

**方式 B：一步直接公开发布**

```powershell
.\publish-github-release.ps1 -NotesFile .\changelog.txt
# 如果不指定更新说明文件，直接运行：
.\publish-github-release.ps1
```

看到 `GITHUB RELEASE OK` 以及两个附件的下载链接即表示发布成功。

### 第 5 步：校验结果（可选）

用户或测试人员下载 `jiapu-<version>-release.apk` 后，可用随附的 `.sha256` 校验完整性：

```powershell
# Windows PowerShell 校验下载后的 APK 哈希
(Get-FileHash .\jiapu-5.0.0-release.apk -Algorithm SHA256).Hash.ToLower()
Get-Content .\jiapu-5.0.0-release.apk.sha256
```

```bash
# Linux / macOS 校验
sha256sum -c jiapu-5.0.0-release.apk.sha256
```

---

## 4. 后续日常发版 SOP

### 4.1 仅发布新版本到 GitHub Releases

1. 递增 [pubspec.yaml](../pubspec.yaml) 中的版本号（例如 `5.0.0+50` → `5.1.0+51`），提交并推送 `main`。
2. 编写 UTF-8 更新日志 `changelog.txt`。
3. 一步完成构建、测试、校验与上传：

```powershell
.\publish-github-release.ps1 -Build -NotesFile .\changelog.txt
```

### 4.2 同时发布到 `jygyt_web` 更新中心与 GitHub Releases（避免重复构建）

先通过 `build-android.ps1` 构建并发布到自建更新中心，再直接复用同一份已校验的 APK 上传到 GitHub Releases（两端文件 SHA-256 完全一致）：

```powershell
# 1. 构建正式包并发布到 jygyt_web（如为 HTTP 内网联调需加 -AllowHttpUpdate）
.\build-android.ps1 -Publish -Channel stable -ChangelogFile .\changelog.txt

# 2. 直接把刚打好的同一份 release APK 上传到 GitHub Releases
.\publish-github-release.ps1 -NotesFile .\changelog.txt
```

### 4.3 发布预发布版本（Beta / RC）

```powershell
.\publish-github-release.ps1 -Tag v5.1.0-beta.1 -Prerelease -NotesFile .\changelog.txt
```

### 4.4 重新上传 / 替换已有 Release 的附件

若同一 Tag 的 Release 已存在，默认不会覆盖，避免误删线上包。确认需要替换时加 `-Overwrite`：

```powershell
# 仅替换 APK 与 .sha256 附件，保留 GitHub 上原有的标题与发布说明
.\publish-github-release.ps1 -Overwrite

# 同时更新标题或将草稿转为正式版
.\publish-github-release.ps1 -Overwrite -Title "v5.0.0 正式版" -Draft:$false
```

---

## 5. 备用方案：GitHub 网页手动上传

若临时无 Token 或需要在浏览器手工操作：

1. 在本地打标签并推送到远端：
   ```powershell
   git tag -a v5.0.0 -m "Release v5.0.0"
   git push origin refs/tags/v5.0.0
   ```
2. 浏览器打开 `https://github.com/jygyt/jiapu-app/releases/new`。
3. 在 **Choose a tag** 中选择 `v5.0.0`，填写标题与更新说明。
4. 将本机 `release/jiapu-5.0.0-release.apk`（以及可选的 `.sha256` 文件）拖入底部附件区，点击 **Publish release**。

---

## 6. 脚本内置校验与参数速查

### 6.1 自动安全校验项

在向 GitHub 发起任何写操作前，[publish-github-release.ps1](../publish-github-release.ps1) 会自动执行：
1. **拦截调试包**：拒绝文件名以 `-debug.apk` 结尾的文件，且通过 `apksigner.bat` 核验签名，即使改名也会拦截 `CN=Android Debug` 调试证书签名的 APK。
2. **清单强校验**：调用 `aapt.exe dump badging` 确认包名为 `cn.jiapu.jiapu`；使用默认 APK 路径时强制比对 APK 内 `versionName` / `versionCode` 与 `pubspec.yaml` 一致。
3. **传输安全**：强制使用 TLS 1.2 + HTTPS 访问 `api.github.com` 与 `uploads.github.com`（防降级、防 Token 泄露至未知域名）。
4. **上传完整性核对**：流式上传并显式附带 `Content-Length`，上传完成后校验 GitHub 返回的 `size` 与 `digest`（SHA-256）与本地完全一致。

### 6.2 参数速查表

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-DryRun` | 关闭 | 仅执行本地校验并打印计划操作，不改 Git 也不请求 GitHub |
| `-Build` | 关闭 | 先调用 `build-android.ps1 -Mode release` 重新构建再上传 |
| `-AllowHttpUpdate` | 关闭 | 配合 `-Build` 使用，透传给 `build-android.ps1` 允许 HTTP 更新源 |
| `-SkipTests` | 关闭 | 配合 `-Build` 使用，跳过 `flutter test`（正式发版不建议开启） |
| `-ApkPath` | `release/jiapu-<version>-release.apk` | 指定待上传的正式 Release APK 路径 |
| `-Tag` | `v<apkVersionName>` | 自定义 Git 标签名 |
| `-Title` | 同 `-Tag` | 自定义 GitHub Release 标题 |
| `-Notes` / `-NotesFile` | 自动生成 | 发布说明字符串或 UTF-8 文件路径（二选一），自动附带 APK 校验信息 |
| `-Draft` | 关闭 | 创建为草稿 Release（不公开，可在网页检查后手动发布） |
| `-Prerelease` | 关闭 | 标记为 Pre-release 预发布版本 |
| `-Overwrite` | 关闭 | 允许删除并重传同名附件；仅当显式传入 `-Title`/`-Notes*`/`-Draft`/`-Prerelease` 时才更新 Release 元信息 |
| `-NoPushTag` | 关闭 | 跳过本地创建与推送 Git 标签（适合远端已有 Tag 或仅草稿验证） |
| `-TargetCommitish` | `HEAD` | 指定创建 Tag 或 Draft Release 时指向的提交或分支 |
| `-AllowDirty` | 关闭 | 允许工作区存在未提交改动时仍在 `HEAD` 打标签 |
| `-Repo` | 自动从 `origin` 解析 | 手动指定 `owner/repo` |
| `-Token` | 读环境变量 / `.env.publish` | 临时通过命令行传入 GitHub Token |
| `-SkipApkVerify` | 关闭 | 跳过 `aapt` 与 `apksigner` 本地校验（仅在无 Android SDK 环境下应急使用） |

---

## 7. 常见问题排查

| 报错或现象 | 原因 | 解决方法 |
| --- | --- | --- |
| `GitHub token is missing` | 未配置 `JIAPU_GITHUB_TOKEN` | 按第 2.2–2.3 节在 `.env.publish` 中填入 Fine-grained PAT |
| `HTTP 401 Bad credentials` | Token 填错、过期或已被吊销 | 在 GitHub 重新生成 PAT 并更新 `.env.publish` |
| `HTTP 403` / `HTTP 404` | Token 未授予本仓库或缺少写权限 | 确认 PAT 已勾选 `jygyt/jiapu-app` 且 `Contents` 为 `Read and write` |
| `Working tree has uncommitted changes` | 本地有未提交改动，防误打标签 | 先 `git commit && git push`，或显式加 `-AllowDirty` |
| `Refusing to upload debug-signed APK` | 选中了 debug 包或未用正式密钥签名 | 运行 `.\build-android.ps1` 构建正式签名包后再传 |
| `APK metadata mismatch with pubspec.yaml` | `pubspec.yaml` 版本已修改但未重新打包 | 运行 `.\publish-github-release.ps1 -Build` 重新构建后上传 |
| `Asset '...' already exists on release` | 同 Tag 下已上传过同名文件 | 确认需替换时附加 `-Overwrite`，或递增版本号发新 Tag |
| 命令行传中文 `-Notes` 出现乱码 | Windows PowerShell 5.1 终端编码差异 | 将中文发布说明保存为 UTF-8 文件，改用 `-NotesFile .\changelog.txt` |
