# 家谱（jiapu-app）应用更新服务文档

本文档描述 `jiapu-app` 与 `jygyt_web` 更新中心之间的协议规范、线上实例配置、客户端状态机、灰度发布 SOP 以及常见故障排查方法。

---

## 1. 整体交互流程

```mermaid
sequenceDiagram
    participant Dev as "发版脚本 (build-android.ps1)"
    participant Server as "jygyt_web 更新中心"
    participant App as "jiapu-app (Android)"

    Dev->>Server: POST /api/publish/software/jiapu/releases (Bearer Token + APK)
    Server->>Server: 解析 APK AndroidManifest / ABI，校验包名与构建号，计算 SHA-256
    Server-->>Dev: 返回 releaseId、version、sha256
    Dev->>Dev: 核对远端 sha256 == 本地 sha256

    App->>Server: GET /api/public/software/jiapu/check-update (If-None-Match)
    alt 无变更
        Server-->>App: 304 Not Modified (复用本地缓存)
    else 有新版本
        Server-->>App: 200 OK + ETag + downloadPath + sha256 + forceUpdate
        App->>App: 弹窗展示日志与「先导出备份」按钮
        App->>Server: GET /api/public/downloads/{id} (Range 断点续传)
        Server-->>App: 206 Partial Content / 200 OK
        App->>App: 流式计算 SHA-256 强校验
        App->>App: 校验通过后经 FileProvider 拉起系统安装器覆盖安装
    end
```

---

## 2. 已部署更新服务实例信息

当前联调/内测更新中心已部署在 `jygyt_web`：

| 配置项 | 当前值 | 说明 |
| --- | --- | --- |
| 服务基址 | `http://222.30.195.143:8080` | 联调环境为 HTTP；公网正式环境建议升级至 HTTPS |
| 管理后台 | `http://222.30.195.143:8080/admin` | 管理员登录管理软件、版本晋升与令牌吊销 |
| 软件 ID / Slug | `id = 2` / `slug = jiapu` | 显示名「家谱」，开启前台展示 |
| 绑定 Android 包名 | `cn.jiapu.jiapu` | 上传 `.apk` 时强制比对包内 `AndroidManifest.xml` |
| 发布令牌 | `id = 2` / `jiapu-android-publish` | 前缀 `jyg_pub_0307`，限定仅可操作 `appId = 2` |
| 首个已发版本 | Release `#3` (`5.0.0` / `versionCode: 50`) | `beta` 通道，`universal`，92.5 MB，SHA-256 已核对 |

> **凭据安全规范**：管理员密码与完整 `JIAPU_PUBLISH_TOKEN` 严禁写入 Git 仓库或文档；本机仅存放在受 `.gitignore` 忽略的 `.env.publish` 文件中。

---

## 3. 服务端 HTTP 接口协议

### 3.1 检查更新（公开接口）

- **地址**：`GET /api/public/software/{slug}/check-update`
- **请求头**：可选 `If-None-Match: <上次 ETag>`
- **查询参数**：

| 参数 | 必填 | 示例 | 说明 |
| --- | --- | --- | --- |
| `platform` | 是 | `android` | 平台标识；无精确匹配时回退 `all` |
| `versionCode` | 是 | `50` | 客户端当前整数构建号（正整数） |
| `arch` | 否 | `arm64-v8a,armeabi-v7a` | 逗号分隔 ABI 优先级列表，服务端自动归一化（`arm64-v8a`→`arm64`、`armeabi-v7a`→`armv7`、`x86_64`→`x64`）并兼容 `universal`/`any` |
| `channel` | 否 | `stable` / `beta` | 默认 `stable`。请求 `stable` 仅匹配正式版；请求 `beta` 同时匹配 `beta` 与更高构建号的 `stable` |

- **决策规则**：
  1. 仅纳入 `is_visible = TRUE`、`update_enabled = TRUE`、含有效 `version_code` 与 64 位 `sha256` 的版本（外链还必须为 `https://`）。
  2. 先在所有兼容架构中取最高 `version_code`，同构建号下按请求 ABI 顺序 > `universal` > `any` 择优。
  3. 仅当 `best.version_code > req.versionCode` 时返回 `hasUpdate = true`。
  4. **强制更新传递**：若目标版本 `force_update = true`，或 `req.versionCode < best.min_supported_code`，或 `(req.versionCode, best.version_code]` 区间内任一兼容中间版本设置强更/最低版本门槛，则 `forceUpdate = true`。

- **成功响应示例（200 OK，附 `ETag` 与 `Cache-Control: no-cache`）**：

```json
{
  "code": 0,
  "message": "ok",
  "data": {
    "hasUpdate": true,
    "forceUpdate": false,
    "channel": "beta",
    "latestVersion": "5.0.0",
    "versionCode": 50,
    "minSupportedCode": null,
    "platform": "android",
    "arch": "universal",
    "releaseId": 3,
    "fileName": "jiapu-5.0.0-release.apk",
    "fileSize": 96955540,
    "sha256": "30a9defa6e4321b85f83d9a51484f18561699a2f8dee6a75c171e9eb58ce3263",
    "changelog": "更新说明...",
    "downloadPath": "/api/public/downloads/3",
    "publishedAt": "2026-12-26T10:37:10.460467Z"
  }
}
```

### 3.2 安装包下载（公开接口）

- **地址**：`GET /api/public/downloads/{release_id}`（相对路径由 `check-update` 的 `downloadPath` 返回，客户端与自身 `UPDATE_BASE_URL` 拼接）
- **特性**：支持 `HEAD` 探测与 `Range: bytes=<offset>-` 断点续传（返回 `206 Partial Content` 与 `Accept-Ranges: bytes`）；生产环境支持 Nginx `X-Accel-Redirect` 零拷贝传输。

### 3.3 CLI / 脚本自动发布接口

- **地址**：`POST /api/publish/software/{slug}/releases`
- **鉴权**：`Authorization: Bearer <JIAPU_PUBLISH_TOKEN>`（独立于管理员 Cookie 会话，支持绑定单个 `appId`）
- **请求格式**：`multipart/form-data`（服务端及 Nginx 放开至 `513 MiB` 流式上传）

| 表单字段 | 必填 | 说明 |
| --- | --- | --- |
| `file` | 是 | `.apk` 安装包文件 |
| `channel` | 否 | `beta`（默认）或 `stable` |
| `updateEnabled` | 否 | `beta` 默认 `true`，`stable` 默认 `false` |
| `version` / `versionCode` / `platform` / `arch` | 否 | 上传 `.apk` 时可省略或由脚本传入，服务端均与 APK 内 `AndroidManifest.xml` 强比对，不一致则拒收返回 400 |
| `changelog` | 否 | UTF-8 更新说明 |
| `forceUpdate` / `minSupportedCode` | 否 | 强制更新开关与最低兼容构建号 |

> **重复构建号保护**：同一 `(app_id, platform, arch, channel)` 下禁止重复 `version_code`（返回 400），如需重传须先在后台删除或隐藏旧记录，或递增 `pubspec.yaml` 构建号。

### 3.4 通道晋升与令牌管理（管理员接口）

- `POST /api/admin/software/releases/{release_id}/promote`：在单事务内将已验收的 `beta` 版本晋升为 `stable`（刷新两个通道的 `is_latest` 槽位），前台 `/software` 页面仅展示 `stable` 正式版。
- `GET / POST / DELETE /api/admin/publish-tokens`：查看令牌元信息、签发新令牌（明文仅创建时返回一次，库中仅存 SHA-256 哈希）或立即吊销泄露令牌。

---

## 4. 客户端更新机制

核心代码位于 [lib/updater.dart](../lib/updater.dart)、[lib/update_ui.dart](../lib/update_ui.dart) 与 [MainActivity.kt](../android/app/src/main/kotlin/cn/jiapu/jiapu/MainActivity.kt)。

### 4.1 编译期配置注入

| Dart Define | 默认值 | 说明 |
| --- | --- | --- |
| `UPDATE_BASE_URL` | `""` | 为空时自动隐藏「应用更新」面板且零网络请求 |
| `UPDATE_APP_SLUG` | `"jiapu"` | 服务端软件标识 |
| `ALLOW_HTTP_UPDATE` | `false` | Release 构建默认强拒非 `https://` 地址；仅显式置 `true` 或 Debug 模式允许 HTTP |

### 4.2 本机偏好键（SQLite `app_pref` 表，不随族谱备份导出）

| 键名 | 默认值 | 用途 |
| --- | --- | --- |
| `update.autoCheck` | `'1'` | 启动时是否自动静默检查更新 |
| `update.channel` | `'stable'` | 当前订阅通道（`stable` / `beta`） |
| `update.ignoredCode` | 空 | 用户选择「忽略此版本」的构建号（对强制更新无效） |
| `update.lastPromptAt` | 空 | 上次普通更新弹窗时间戳，12 小时内防重复打扰 |
| `update.etag` / `update.etagKey` / `update.cachedResponse` | 空 | ETag 条件请求缓存；切换通道或升级后自动失效 |

### 4.3 安全下载与安装保护

1. **手动逐跳重定向（最多 5 跳）**：禁用 `HttpClient` 自动跟随重定向，逐跳校验 `Location` 协议，正式包严禁 HTTPS 降级至 HTTP，且不透传敏感头给第三方外链。
2. **断点续传与取消**：写入 `<cacheDir>/updates/release-<id>-<versionCode>.apk.part`，支持 `206` 追加、`200` 截断重写、`416` 清理重试与空闲超时中止；用户取消保留 `.part` 供下次续传。
3. **强制完整性校验**：下载完成后流式计算 SHA-256，与接口返回值逐字节比对一致才重命名为 `.apk`，不匹配立即删文件并提示重试。
4. **单机数据安全与安装**：弹窗内置「先导出备份」入口（即便强制更新也允许先导出备份）；校验通过后经 `canInstallPackages` 引导授权「安装未知应用」，再通过受限 `FileProvider`（仅开放 `cacheDir/updates/`，且 `MainActivity.kt` 做 `canonicalFile` 越界校验）拉起系统安装器。

---

## 5. 日常发版与排查 SOP

### 5.1 常规灰度发版步骤

1. 递增 [pubspec.yaml](../pubspec.yaml) 版本号（如 `5.1.0+51`），编写 UTF-8 更新日志文件。
2. 发布至 `beta` 通道：
   ```powershell
   .\build-android.ps1 -Publish -AllowHttpUpdate -Channel beta -ChangelogFile .\changelog.txt
   ```
3. 在测试机进入「更多 → 应用更新 → 更新通道 → 体验版（Beta）」点击「检查更新」，完成下载、校验、覆盖安装与数据核对。
4. 验证无误后，登录后台 `http://222.30.195.143:8080/admin` 点击该版本的「晋升为正式版」，全量 `stable` 用户即可在冷启动或手动检查时收到更新。

### 5.2 切换至正式 HTTPS 域名

当服务端配置好域名与 TLS 证书后：
1. 将本机 `.env.publish` 中的 `JIAPU_UPDATE_BASE_URL` 与 `JIAPU_PUBLISH_URL` 改为 `https://<domain>`。
2. 以后执行 `.\build-android.ps1 -Publish ...` 时去掉 `-AllowHttpUpdate`，即全面开启端到端 HTTPS 强校验。

### 5.3 常见问题排查

| 现象 | 常见原因 | 处理方式 |
| --- | --- | --- |
| 「更多」页看不到「应用更新」面板 | 编译时未注入 `UPDATE_BASE_URL` 或运行在非 Android 平台 | 检查 `.env.publish` 是否存在并重新通过 `build-android.ps1` 编译 |
| Release 包检查更新报错“仅允许 HTTPS” | 使用 `http://` 地址但打包时未传 `-AllowHttpUpdate` | 内网联调时加 `-AllowHttpUpdate`，公网正式使用请切 HTTPS |
| 上传返回 400“包名/版本号不一致”或“重复构建号” | 同通道已存在该 `versionCode` 或 APK 包名非 `cn.jiapu.jiapu` | 递增 `pubspec.yaml` 中 `+<code>`，或在后台删除旧重复记录 |
| 上传返回 401 / 403 | `.env.publish` 中令牌过期、被吊销或绑定了其他软件 | 在后台「发布令牌」重新签发绑定 `jiapu` 的令牌并更新 `.env.publish` |
| 下载完成后安装失败“与现有软件包冲突” | 手机上装的是旧版 Debug 签名包，无法直接覆盖 Release 签名包 | 先在旧包导出备份 → 卸载旧 Debug 包 → 安装 Release 包 → 导入备份 |
