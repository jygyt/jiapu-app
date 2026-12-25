# 基于 `jygyt_web` 管理 `jiapu-app` 自动更新设计文档（方案 B + C）

- **日期**：2026-12-25
- **涉及仓库**：
  - 服务端与管理后台：`c:\Users\yunzai\gitSpace\jygyt_web`（Rust Axum 0.8 + PostgreSQL 16 + React Shadcn Admin + Nginx）
  - 客户端与构建脚本：`c:\Users\yunzai\gitSpace\jiapu-app`（Flutter 移动端，Android 为主，SQLite 本地单机库）
- **选定路线**：方案 B（扩展 `jygyt_web` 现有「软件发布管理」为标准自动更新中心）+ 方案 C（多通道 `stable`/`beta`、服务端 APK 自动解析校验、发布 API Token 与一键打包推送）

---

## 1. 背景与目标（Intent & Why）

`jiapu-app` 目前是纯离线单机家谱 App（`applicationId = cn.jiapu.jiapu`，当前版本 `5.0.0+50`），没有任何联网与更新机制；构建脚本 `build-android.ps1` 目前产出约 194 MB 的 debug APK，全靠人工拷贝覆盖安装。

同工作空间下的 `jygyt_web` 已经内置了较完善的「软件发布管理」模块（`software_apps` / `software_releases`），具备最高 512 MB 的 `.apk` 流式上传、自动计算 SHA-256、Range 断点续传、Nginx `X-Accel-Redirect` 零拷贝下载、防刷下载计数和历史 slug 跳转能力。

本设计目标是：**将 `jygyt_web` 现有软件发布体系升级为通用的公共 App 更新平台**，在不破坏前台作品展示与软件下载中心的前提下，提供平台无关的标准化版本管理、多通道灰度验证、APK 完整性解析、一键发版接口以及清晰完善的《第三方 App 对接说明》；同时将 `jiapu-app` 作为首个完整接入样板，固化正式签名打包并以极简依赖实现安全可靠的 Android 应用内覆盖升级。

---

## 2. 范围划分

### 2.1 Goals（本次必须实现）
1. **`jygyt_web` 自动更新管理中心**
   - 扩展版本数据模型：支持整数构建号 `version_code`、发布通道 `channel`（`stable` / `beta`）、推送开关 `update_enabled`、强制更新 `force_update`、最低兼容构建号 `min_supported_code`，以及软件级 `package_name` 绑定。
   - 服务端上传 `.apk` 时自动解析二进制 `AndroidManifest.xml` 与 `lib/` 目录，自动提取/校验 `packageName`、`versionName`、`versionCode` 和 ABI 架构，杜绝传错包或手填错构建号。
   - 提供专用公开检查更新接口 `GET /api/public/software/{slug}/check-update`，支持平台与多 ABI 回退匹配、多通道逻辑、跨版本强更传递判定与 ETag 缓存。
   - 管理后台支持发布/编辑更新策略、`beta → stable` 一键晋升、在线模拟检查更新、独立发布令牌（Publish Token）的创建与吊销。
   - 提供面向脚本/CI 的独立发布接口 `POST /api/publish/software/{slug}/releases`（Bearer Token 鉴权 + Nginx 513 MB 流式上传配置）。
   - 提供完善的公共平台对接文档 `jygyt_web/docs/APP_UPDATE_INTEGRATION.md`（并从 `jygyt_web/README.md` 与后台抽屉显式链接/指引），涵盖快速接入清单、`check-update` 完整协议、ABI 归一化表、ETag/304、Range 断点下载与外链 307 安全规范、Publish Token 与 CI/CLI（`curl` / PowerShell / GitHub Actions）自动发版示例，以及 Android / 桌面端客户端对接要点，方便后续任意 App 直接接入。
2. **`jiapu-app` 正式打包、一键推包与应用内更新**
   - 切换至固定正式 release keystore 签名，禁止正式发版静默回退 debug 签名；大幅减小包体并保证跨机器构建可永久覆盖升级。
   - 扩展 `build-android.ps1`，支持编译验证正式 release APK 并通过 `-Publish` 一键上传至 `jygyt_web`（默认进入 `beta` 通道验证）。
   - Android 客户端以最小依赖（Dart 内置 `HttpClient` + 已有 `crypto` + 扩展现有 `jiapu/device` 原生通道）实现启动静默检查、手动检查、通道切换、升级前备份引导、Range 断点续传、SHA-256 强制校验与系统安装器覆盖安装。

### 2.2 Non-Goals（本次明确不做）
- 不做按设备比例/用户分组的渐进式百分比灰度放量（`beta` / `stable` 双通道已覆盖先测后推需求）。
- 不做热更新或差分补丁（bsdiff / Tinker），统一走完整 APK 覆盖安装。
- 不做 iOS 端内自更新或 HarmonyOS NEXT 工程适配（iOS 侧不显示 APK 更新入口；`jygyt_web` 接口本身保持平台无关，未来可扩展）。
- 不上传任何家谱业务数据到 `jygyt_web`，保持 `jiapu-app` 离线隐私单机定位。

### 2.3 Anti-Goals（绝对不可触发的失败情形）
- 不能因签名不统一或错误引导卸载，导致用户本机 SQLite 数据库和 `.media` 照片丢失。
- 不能跳过 SHA-256 校验、在用户不知情时静默拉起安装，或因默认明文 HTTP 暴露中间人劫持风险。
- 不能破坏 `jygyt_web` 现有前台 `/software` 页面、`sa-token` 管理员会话安全边界，或 `scripts/portal_backup.py` 备份/恢复机制。

---

## 3. 备选方案与选型结论（Approaches）

在确定方向前评估了 3 套方案：
- **方案 A（零改表轻量复用）**：`jygyt_web` 不改表，客户端直接消费 `/api/public/software/{slug}` 解析版本号字符串。优点是改动极小；缺点是缺少 `versionCode` 精准比对，无法控制强制更新、最低版本和“先上传自测再开启推送”。
- **方案 B（扩展 `jygyt_web` 软件模块为标准更新中心）**：给 `software_releases` 补 `version_code`、`update_enabled`、`force_update`、`min_supported_code` 与专用 `check-update` 接口，客户端固化正式签名并做轻量更新器。
- **方案 C（多通道 + APK 自动解析 + 一键发版流水线）**：在方案 B 基础上增加 `stable`/`beta` 通道晋升、服务端 APK 二进制清单解析校验、发布 API Token 和本地脚本一键推送。

**用户选定：方案 B + C。** 原因：既复用 `jygyt_web` 现成的大文件流式存储与 Nginx 零拷贝下载，又把高频发版最容易出错的“版本号/包名手填错、发版前没真机测覆盖安装、手动开网页传大包”三个痛点一次解决。

---

## 4. 关键约束与既有代码边界

1. **`jygyt_web` 鉴权与代理边界**
   - `backend/src/main.rs` 使用 `SaTokenLayer::with_path_auth` 统一拦截 `/api/admin/**`，排除 `/api/public/**`、`/health`、`/api/auth/login`。因此 CLI 发布接口必须挂在独立前缀 `/api/publish/**`（不走 `sa-token` Cookie 会话，而是独立校验发布 Token）。
   - `frontend/nginx.conf` 默认 `client_max_body_size 10m`，仅对 `/api/admin/software/[0-9]+/releases/upload` 放开了 `513m` 和 `proxy_request_buffering off`；新的 `/api/publish/**` 上传路由必须加同等配置。
   - 生产环境启用 `NGINX_ACCEL_REDIRECT=true` 零拷贝下载；本地开发直连 Rust API 走流式 `Range` 下载。两套下载路径必须均被新接口复用。
   - 生产反代前置时，客户端不应依赖服务端猜测自身外网域名，检查接口应返回相对 `downloadPath`，由客户端与自身配置的 `UPDATE_BASE_URL` 拼接。
2. **`jiapu-app` 工程与应用特性**
   - 依赖极其克制（`pubspec.yaml` 仅 9 个运行依赖），原生能力全部集中在 `MainActivity.kt` 的 `jiapu/device` 和 `jiapu/ocr` 两个 `MethodChannel`。
   - 应用锁开启时，`MainActivity.onStop()` 会盖上 `shieldBook()`；拉起系统安装器或系统授权页返回后重新验证锁屏属于既有正常行为（与 `file_picker` 一致），不得破坏锁屏保护。
   - **从旧版 Debug 包迁移的硬约束**：现有已安装 `jiapu-*-debug.apk` 的手机使用 debug keystore 签名，Android 系统不允许用新的 release keystore 包直接覆盖安装。首次切到正式签名版前，用户需执行一次「导出备份 → 卸载旧调试包 → 安装正式签名包 → 导入备份」；此后所有版本均可无损覆盖更新。

---

## 5. 详细设计

### 5.1 `jygyt_web` 数据库迁移（`backend/migrations/0005_app_updates.sql`）

1. **`software_apps` 新增列**：
   - `package_name VARCHAR(255)`（可空，默认 `NULL`）：用于绑定客户端包名（如 `cn.jiapu.jiapu`）。非空时，上传 `.apk` 必须与包内 `AndroidManifest.xml` 的 `package` 一致。
2. **`software_releases` 新增列**：
   - `version_code INT CHECK (version_code IS NULL OR version_code > 0)`
   - `channel VARCHAR(16) NOT NULL DEFAULT 'stable' CHECK (channel IN ('stable', 'beta'))`
   - `update_enabled BOOLEAN NOT NULL DEFAULT TRUE`
   - `force_update BOOLEAN NOT NULL DEFAULT FALSE`
   - `min_supported_code INT CHECK (min_supported_code IS NULL OR min_supported_code > 0)`
   - 索引：`idx_software_releases_update_lookup ON software_releases (app_id, platform, channel, is_visible, update_enabled, version_code DESC, id DESC)`。
   - 兼容存量数据：已有记录自动获得 `channel = 'stable'`、`update_enabled = TRUE`、`force_update = FALSE`、`version_code = NULL`，不影响既有桌面软件下载。
3. **新增表 `publish_tokens`**（用于 CLI / CI 自动化推包）：
   - `id BIGSERIAL PRIMARY KEY`
   - `name VARCHAR(64) NOT NULL`
   - `app_id BIGINT REFERENCES software_apps(id) ON DELETE CASCADE`（非空表示仅限发布到该软件；空表示可发布到任意软件；后台默认推荐绑定具体软件）
   - `token_prefix VARCHAR(16) NOT NULL`（展示前缀，如 `jyg_pub_9f3a`）
   - `token_hash VARCHAR(64) NOT NULL UNIQUE`（明文 Token 的 SHA-256 十六进制哈希，数据库不存明文）
   - `created_by BIGINT REFERENCES sys_users(id) ON DELETE SET NULL`
   - `last_used_at TIMESTAMPTZ`
   - `expires_at TIMESTAMPTZ`（可空，空为不过期）
   - `is_revoked BOOLEAN NOT NULL DEFAULT FALSE`
   - `created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`
   - 索引：`idx_publish_tokens_app ON publish_tokens (app_id)`。

> 说明：`scripts/portal_backup.py` 使用 PostgreSQL 整库转储，新增表与列自动纳入备份恢复范围，无需额外改备份格式。

---

### 5.2 `jygyt_web` 后端业务规则与接口契约

#### 5.2.1 `is_latest` 槽位与前台门户兼容
- `ensure_latest_for_slot` 的槽位维度从 `(app_id, platform, LOWER(arch))` 扩展为 **`(app_id, platform, LOWER(arch), channel)`**，使 `stable` 和 `beta` 各自独立维护最新版本标记。
- **前台公开软件列表与详情页均只展示正式版（用户已确认）**：
  - `GET /api/public/software` 与 `GET /api/public/software/{slug}` 均仅查询 `r.is_visible = TRUE AND r.channel = 'stable'` 的版本（附带 `versionCode` 等新字段），不在公开网站暴露内部 `beta` 包，避免网页访客误下测试版。
  - `beta` 版本在数据库中保持 `is_visible = TRUE`（作为总上下架开关），确保 `GET /api/public/software/{slug}/check-update?channel=beta` 与 `GET /api/public/downloads/{release_id}` 正常向已切到体验版通道的 App 提供检查与下载；若管理员在后台手动将某 `beta` 设为隐藏（`is_visible = FALSE`），则同时阻断端内检查与下载。

#### 5.2.2 服务端 APK 自动解析与校验（`backend/src/services/apk_parser.rs`）
当本地上传的安装包扩展名为 `.apk`（无论是后台表单上传还是 `/api/publish/**` 上传）时，文件落盘后在 `tokio::task::spawn_blocking` 中解析：
1. 读取 ZIP 归档中的 `AndroidManifest.xml`（Android 二进制 AXML 格式）并扫描 `lib/<abi>/` 路径，提取：
   - `package_name: String`
   - `version_name: String`
   - `version_code: i32`（支持标准 32 位 `versionCode`；如遇超过 `i32::MAX` 的 `versionCodeMajor` 组合则返回明确校验错误）
   - `detected_arch: String`：仅含 `arm64-v8a` → `arm64`；仅含 `armeabi-v7a` → `armv7`；仅含 `x86_64` → `x64`；含多个 ABI 或无原生 `lib/` → `universal`。
2. **强校验规则**：
   - 非合法 ZIP 或缺少可解析 `AndroidManifest.xml` / 无效 `versionCode` → 返回 `400 BadRequest`，并由现有 `PendingFile` RAII 守卫自动删除临时落盘文件。
   - 若所属 `software_apps.package_name` 已配置且不等于 APK `package_name` → 返回 `400`，明确提示“APK 包名与软件绑定包名不一致”。
   - 若所属 `software_apps.package_name` 为空且本次上传的平台为 `android` → 允许上传，不强制自动写回（或提示管理员可在软件信息中绑定包名，设计者暂定：不静默篡改软件配置，由管理员显式绑定）。
   - **字段填充与冲突校验**：
     - 表单未提供 `version` 时，自动采用 APK 的 `version_name`；若手动提供了 `version`，剥离可选前导 `v`/`V` 后须与 APK `version_name` 一致，否则拒绝并返回 400。
     - 表单未提供 `versionCode` 时，自动采用 APK 的 `version_code`；若手动提供了 `versionCode` 且与 APK 内值不等，返回 400 阻止错填。
     - 表单未提供 `arch`（或传 `auto`）时，自动采用 `detected_arch`；表单显式指定了 `arch` 且与检测不矛盾时以表单为准（`universal`/`any` 始终允许覆盖）。
     - 若平台未显式指定，上传 `.apk` 时自动默认 `platform = "android"`。
   - 若同一 `(app_id, platform, LOWER(arch), channel)` 已存在相同 `version_code` 的可见版本 → 允许上传还是拒绝？**设计者暂定：返回 `400` 拒绝重复 `version_code`（同一通道+平台+架构下构建号不可重复，避免客户端死循环或命中旧包；如需重传应先删除或隐藏旧记录）**。

#### 5.2.3 专用检查更新公开接口
- **路由**：`GET /api/public/software/{slug}/check-update`（公开，支持 `software_links` 历史 slug 解析，带 `ETag` 与 `Cache-Control: no-cache`）
- **Query 参数**：
  - `platform`（必填）：`android` / `ios` / `windows` / `macos` / `linux` / `all`
  - `versionCode`（必填）：正整数，客户端当前构建号
  - `arch`（可选，默认 `any`）：支持单个值（如 `arm64`）或按优先级排列的逗号分隔列表（如 `arm64-v8a,armeabi-v7a` 或 `arm64,armv7`，服务端统一做 ABI 别名归一化：`arm64-v8a` → `arm64`、`armeabi-v7a` → `armv7`、`x86_64` → `x64`）
  - `channel`（可选，默认 `stable`）：`stable` | `beta`
- **匹配与决策规则**：
  1. 仅查询满足 `a.is_visible = TRUE AND r.is_visible = TRUE AND r.update_enabled = TRUE AND r.version_code IS NOT NULL AND LENGTH(r.sha256) = 64` 的发布记录；对外链型记录（`r.source_type = 'external'`）同时要求 `r.file_path ILIKE 'https://%'`（确保任何历史未填 SHA-256 或明文 HTTP 的外链不会进入自动更新候选，避免遮蔽合法更新包）。
  2. 通道过滤：
     - 请求 `stable`：只匹配 `r.channel = 'stable'`。
     - 请求 `beta`：匹配 `r.channel IN ('stable', 'beta')`（确保体验版用户在更高构建号的正式版发布后也能自动升级到正式版）。
  3. 平台过滤：优先匹配 `r.platform = $platform`，无候选时回退 `r.platform = 'all'`。
  4. 架构选择：先在满足当前通道和平台的候选中找出所有兼容架构（命中请求 `arch` 列表中的任一架构，或 `universal`，或 `any`）；**首先按 `version_code DESC` 选出最高可用构建号**，在同一最高 `version_code` 下再按架构精确优先级（请求列表靠前的 ABI > `universal` > `any`）挑选最匹配的安装包。（避免旧版 `arm64` 压过新版 `universal` 包！）
  5. 升级与强制更新判定：
     - 无候选或 `best.version_code <= req.versionCode`：`hasUpdate = false`，`forceUpdate = false`。
     - 有更新（`best.version_code > req.versionCode`）：以下任一条件成立即 `forceUpdate = true`：
       1. `best.force_update == true`；
       2. `best.min_supported_code` 非空且 `req.versionCode < best.min_supported_code`；
       3. 在 `(req.versionCode, best.version_code]` 区间内，存在任一同通道/平台/兼容架构的可见且开启推送的版本设置了 `force_update = true` 或 `min_supported_code > req.versionCode`（防止跨版本跳过关键强更）。
- **响应格式**：
  ```json
  {
    "code": 0,
    "message": "ok",
    "data": {
      "hasUpdate": true,
      "forceUpdate": false,
      "channel": "stable",
      "latestVersion": "5.1.0",
      "versionCode": 51,
      "minSupportedCode": 48,
      "platform": "android",
      "arch": "universal",
      "releaseId": 12,
      "fileName": "jiapu-5.1.0-release.apk",
      "fileSize": 32505856,
      "sha256": "e3b0c442...",
      "changelog": "修复若干问题，优化谱图缩放",
      "downloadPath": "/api/public/downloads/12",
      "publishedAt": "2026-12-25T10:00:00Z"
    }
  }
  ```
  当无更新时，`hasUpdate: false`、`forceUpdate: false`，其余最新版本字段如存在则仍可返回当前最新元信息（无任何可用版本时为 `null`），方便客户端展示“当前已是最新版本”。

#### 5.2.4 后台管理接口扩展（走 `AdminUser`）
- `POST /api/admin/software` 与 `PUT /api/admin/software/{id}`：支持 `packageName`（可选，校验合法 Android 包名格式或空值）。
- `POST /api/admin/software/{app_id}/releases/upload`、`POST /api/admin/software/{app_id}/releases/external`、`PUT /api/admin/software/releases/{release_id}`：支持 `versionCode`、`channel`、`updateEnabled`、`forceUpdate`、`minSupportedCode`。
  - **外链自动更新安全校验（用户已确认）**：通过 `releases/external` 创建或通过 `PUT /releases/{id}` 编辑外链记录时，若开启 `updateEnabled = true`，后端**强制校验**三项：`externalUrl` 必须为 `https://`、必须填写合法 64 位十六进制 `sha256`、必须填写正整数 `versionCode`（同时校验同槽位 `version_code` 不重复）；若不满足返回 `400` 明确提示。外链仅用于前台网页下载时可设 `updateEnabled = false`，保留原有选填体验（新建外链时后端默认 `updateEnabled = false`，除非前端显式开启并填全上述字段）。
- **新增** `POST /api/admin/software/releases/{release_id}/promote`：
  - 请求体（均可选）：`{ updateEnabled?: boolean, forceUpdate?: boolean, minSupportedCode?: number | null }`
  - 将目标 `beta` 记录在同一事务内切换为 `channel = 'stable'`、`is_latest = true`、`is_visible = true`（`update_enabled` 默认 `true`；若目标为外链且晋升后 `update_enabled = true`，同样校验 `https://`、64 位 `sha256` 与正整数 `version_code`），检查 `stable` 通道无重复 `version_code`，刷新 `beta` 与 `stable` 两个槽位的 `is_latest` 状态。
- **新增发布令牌管理接口**：
  - `GET /api/admin/publish-tokens`：列出令牌元信息（不含哈希与明文，显示名称、绑定软件、前缀、创建时间、过期时间、最近使用时间、状态）。
  - `POST /api/admin/publish-tokens`：入参 `{ name, appId?, expiresInDays? }`，使用 `OsRng` 生成 32 字节随机高熵令牌（格式 `jyg_pub_<64位hex>`），仅在此次响应返回一次明文，库中仅存 SHA-256 哈希和前 12 位前缀。
  - `DELETE /api/admin/publish-tokens/{id}`：标记 `is_revoked = TRUE`（立即失效）。

#### 5.2.5 CLI / 脚本发布接口（独立前缀 `/api/publish/**`）
- **鉴权**：在 `build_path_auth_config()` 中将 `/api/publish/**` 显式排除出 `SaTokenLayer`，路由内部使用专用 Axum Extractor `PublishTokenAuth`：
  - 解析 `Authorization: Bearer <token>`；计算 SHA-256 查询 `publish_tokens WHERE token_hash = $1 AND is_revoked = FALSE AND (expires_at IS NULL OR expires_at > NOW())`；
  - 校验 `token.app_id`（非空时必须等于目标 `slug` 对应软件的 `id`，否则返回 `403`）；
  - 异步或顺带更新 `last_used_at = NOW()`。
- **路由**：`POST /api/publish/software/{slug}/releases`（按 `slug` 定位软件，通过 `software_links` 同样兼容别名）
  - 复用与管理员上传一致的流式落盘、SHA-256 计算、APK 解析校验与入库逻辑；`DefaultBodyLimit` 设为 `MAX_RELEASE_UPLOAD_BYTES + 1 MiB`（513 MiB）。
  - Multipart 字段：`file`（必填）、`channel`（默认 `beta`）、`updateEnabled`（`beta` 默认 `true`，`stable` 默认 `false`——防止脚本误发直接推给全体正式用户，除非显式传 `true`）、`version`（APK 可省略自动提取）、`versionCode`（APK 可省略自动提取）、`platform`（APK 默认 `android`）、`arch`（APK 默认自动检测）、`changelog`、`forceUpdate`（默认 `false`）、`minSupportedCode`、`isLatest`（默认 `true`）、`isVisible`（默认 `true`）。
- **Nginx 同步更新**（`frontend/nginx.conf`）：新增 `location ~ ^/api/publish/software/[A-Za-z0-9_-]+/releases$`，配置 `client_max_body_size 513m`、`proxy_request_buffering off`、`proxy_read_timeout 600s`、`proxy_send_timeout 600s`。

---

### 5.3 `jygyt_web` 管理后台 UI 增强

1. **软件编辑抽屉**（`SoftwareAppSheet.tsx`）：新增「Android 包名（可选）」字段（如 `cn.jiapu.jiapu`），附说明“填写后上传 APK 将强制核对包名，防止传错安装包”。
2. **版本与自动更新抽屉**（`SoftwareReleasesSheet.tsx`）：
   - **顶部折叠/紧凑卡片「自动更新接入与测试」**：
     - 展示通用接入参数摘要（`slug`、检查更新端点模板、CI 推包端点模板，一键复制 `check-update` URL 与 `curl` 发布示例），并标注不同平台（Android/Windows/macOS/Linux）均可复用同一套接口；
     - 内置「模拟检查」小工具：选择平台/通道/架构并输入模拟 `versionCode`，直接请求真实公开接口展示结果徽章（有更新 / 已最新 / 强制更新 + 命中版本与下载路径）。
   - **发布新版本表单**：
     - 新增 `构建号 (versionCode)`（当选择 `.apk` 时提示“留空将自动从 APK 提取并校验”）、`通道`（正式版 `stable` / 测试版 `beta`）、`开启自动更新推送` 开关（本地上传默认开，外链模式默认关；外链模式开启时实时校验并提示 `https://` 链接、64 位 SHA-256 与构建号必填）、`强制更新` 开关、可选 `最低兼容构建号`。
   - **已发布版本列表**：
     - 每条记录展示 `versionCode` 徽章（如 `#51`）、`Beta` / `正式` 徽章、`推送中` / `已暂停推送` 快速切换开关、`强制更新` 警告徽章；
     - `beta` 版本行内提供「晋升为正式版」操作按钮（带二次确认，确认后立即切换至 `stable` 并生效）；
     - 编辑表单支持修改 `versionCode`、`channel`、`updateEnabled`、`forceUpdate`、`minSupportedCode`、`changelog`、`isLatest`。
3. **系统设置 → 安全分栏**（`SettingsPage.tsx`，同时在软件页顶部放一个跳转快捷入口）：
   - 新增「CI / 脚本发布令牌」管理区：创建令牌弹窗（名称、限定软件下拉、有效期）、创建成功后一次性明文展示与一键复制、令牌列表与一键吊销。

---

### 5.4 `jiapu-app` 正式签名打包与一键推包链路

1. **正式 Release 签名配置（`android/app/build.gradle.kts`）**：
   - 从 `android/key.properties`（格式：`storeFile=...`、`storePassword=...`、`keyAlias=...`、`keyPassword=...`）读取签名信息，同时允许环境变量覆盖（`JIAPU_KEYSTORE_PATH` 等）。
   - 当执行 `release` 任务时若缺少正式签名配置，**直接抛出 Gradle 配置异常中止构建**，绝不静默使用 debug 签名。
   - `.gitignore` 追加忽略 `android/key.properties`、`*.jks`、`*.keystore`、`.env.publish`。
   - 在仓库文档中补充首次生成 keystore 的 `keytool` 一行命令与异地备份提醒（keystore 遗失将导致未来无法覆盖升级）。
2. **改造 `build-android.ps1`**：
   - 支持命名参数：
     - `-Mode release|debug`（默认 `release`；保留 `-Mode debug` 供本地无 keystore 快速调试）
     - `-UpdateBaseUrl`（可由 `.env.publish` 中的 `JIAPU_UPDATE_BASE_URL` 默认带入）
     - `-AppSlug`（默认 `jiapu`）
     - `-Publish`（开关：打包测试通过后自动上传到 `jygyt_web`）
     - `-Channel beta|stable`（默认 `beta`）
     - `-UpdateEnabled`（可选覆盖；未传时 `beta` 默认 `true`，`stable` 默认 `false`）
     - `-ForceUpdate`（开关，默认 `false`）
     - `-MinSupportedCode`（可选整数）
     - `-Changelog` / `-ChangelogFile`（更新日志文本或文件）
   - 构建流程：
     1. `flutter pub get` → `flutter test --no-pub`。
     2. 解析 `pubspec.yaml` 的 `version: <name>+<code>` 并同步 `android/local.properties`。
     3. 若为 `release` 模式，调用 `flutter build apk --release --dart-define=UPDATE_BASE_URL=... --dart-define=UPDATE_APP_SLUG=...`（支持后续按需扩展 `--split-per-abi`，默认产出通用包 `universal`，单包管理最省心，体积预计远小于当前 194 MB debug 包）。
     4. 使用 `aapt dump badging` 强校验产物的 `packageName == 'cn.jiapu.jiapu'`、`versionName`、`versionCode`，复制到 `release/jiapu-<version>-release.apk` 并校验本地哈希。
     5. 若启用 `-Publish`：读取 `.env.publish` 或环境变量中的 `JIAPU_PUBLISH_URL`（默认同 `JIAPU_UPDATE_BASE_URL`）与 `JIAPU_PUBLISH_TOKEN`，以 multipart HTTP 请求上传至 `/api/publish/software/<slug>/releases`，核对响应中的 `sha256` 与本地文件一致，打印版本 ID、通道与推送状态。

---

### 5.5 `jiapu-app` 客户端自动更新设计

#### 5.5.1 Android 权限与原生通道扩展
- **`android/app/src/main/AndroidManifest.xml`**：
  - 增加 `<uses-permission android:name="android.permission.INTERNET"/>`
  - 增加 `<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>`
  - 注册 `androidx.core.content.FileProvider`（`android:authorities="${applicationId}.fileprovider"`、`exported="false"`、`grantUriPermissions="true"`），配合 `res/xml/file_paths.xml` 仅暴露 `<cache-path name="updates" path="updates/"/>`。
- **`MainActivity.kt`（扩展现有 `MethodChannel("jiapu/device")`）**：
  - `appInfo`：返回 `{ packageName, versionName, versionCode, abis: Build.SUPPORTED_ABIS.toList(), cacheDir: cacheDir.absolutePath }`。
  - `canInstallPackages`：Android 8.0+ 返回 `packageManager.canRequestPackageInstalls()`，低版本返回 `true`。
  - `openInstallPermission`：跳转 `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES`（指向 `package:$packageName`）。
  - `installApk(path: String)`：校验文件位于 `cacheDir/updates` 下且存在，生成 `FileProvider` `content://` URI，发送 `Intent(ACTION_VIEW)`（`setDataAndType(uri, "application/vnd.android.package-archive")`，添加 `FLAG_GRANT_READ_URI_PERMISSION | FLAG_ACTIVITY_NEW_TASK`）。

#### 5.5.2 本地配置存储（`lib/storage.dart`）
- 在 `LocalStore.extra` 中新增轻量表：`CREATE TABLE IF NOT EXISTS app_pref(key TEXT PRIMARY KEY, value TEXT NOT NULL)`（不写入族谱 JSON 备份，保持设备本地隔离，且可直接走 `sqflite_common_ffi` 跑单元测试）。
- 存储键：
  - `update.autoCheck`：`'1'` / `'0'`（默认 `'1'`）
  - `update.channel`：`'stable'` / `'beta'`（默认 `'stable'`）
  - `update.ignoredCode`：被用户点“忽略此版本”的整数构建号字符串
  - `update.lastPromptAt`：上次**非强制**自动更新弹窗的毫秒时间戳（默认 12 小时内不再重复弹出普通更新提示；手动点击「检查更新」或命中强制更新不受此限制）
  - `update.etag` / `update.etagKey` / `update.cachedResponse`：上次成功检查返回的 ETag、对应查询键（`channel:versionCode:abis`）与响应 JSON，供冷启动发 `If-None-Match` 条件请求并在返回 `304 Not Modified` 时复用结果；切换通道或本地 `versionCode` 变化时自动失效旧 ETag。

#### 5.5.3 更新核心服务（新增 `lib/updater.dart`）
- **配置注入**：
  - `const updateBaseUrl = String.fromEnvironment('UPDATE_BASE_URL');`
  - `const updateAppSlug = String.fromEnvironment('UPDATE_APP_SLUG', defaultValue: 'jiapu');`
  - `const allowHttpUpdate = bool.fromEnvironment('ALLOW_HTTP_UPDATE');`
  - 若 `updateBaseUrl` 为空，更新能力自动处于未启用状态（不发任何网络请求）。
  - 正式 release 包默认拒绝非 `https://` 地址（除非构建时显式注入 `ALLOW_HTTP_UPDATE=true` 或处于 debug 模式，方便局域网联调）。
- **检查更新（支持 ETag 条件请求）**：
  - 使用 Dart 标准库 `HttpClient`（连接与请求超时 8 秒），请求 `GET <baseUrl>/api/public/software/<slug>/check-update?platform=android&arch=<abis>&versionCode=<code>&channel=<channel>`。
  - 若本地 `update.etagKey` 匹配当前查询参数且 `update.etag` 非空，则附带 `If-None-Match` 请求头；服务端返回 `304 Not Modified` 时直接解析并复用 `update.cachedResponse`；返回 `200 OK` 时刷新缓存。
  - 强校验响应中的 `sha256`（64 位十六进制）、`downloadPath`（必须以 `/api/public/downloads/` 开头）和 `versionCode`。
- **断点下载、安全重定向与完整性校验（支持本地托管与外链 307 跳转）**：
  - 下载至 `<cacheDir>/updates/release-<id>-<versionCode>.apk.part`。
  - **逐跳重定向校验（用户已确认）**：在 `HttpClientRequest` 上显式关闭自动跳转（`followRedirects = false`），自行处理 `301`/`302`/`303`/`307`/`308`（最多 5 跳）：
    - 每一跳解析 `Location`（支持相对/绝对 URI），正式包严格校验目标仍为 `https://`（严禁 HTTPS → HTTP 协议降级）；
    - 每一跳按需重新带上 `Range: bytes=<existingLen>-` 请求头（同时避免把无关敏感头透传给第三方外链域名）。
  - **Range 续传与未知大小兼容**：
    - 若 `.part` 已存在且非空，发送 `Range: bytes=<existingLen>-` 续传：返回 `206 Partial Content` 时校验 `Content-Range` 起始字节一致后追加写入；返回 `200 OK` 时截断重头写入；返回 `416 Range Not Satisfiable` 时清空 `.part` 重试一次。
    - 对外链型发布包可能出现 `fileSize == 0` 且响应无 `Content-Length` 的情况，下载 UI 自动切换为不确定进度条并展示已下载字节数（MB）。
  - 支持用户点击取消（中止流并保留 `.part` 以便下次续传）。
  - 下载结束后以流式读取计算 SHA-256（使用现有 `package:crypto`），与接口返回的 `sha256` 全匹配才重命名为 `.apk`；若校验失败立即删除文件并向用户报错“安装包校验失败，请重试”。
  - 每次检查更新成功后清理 `<cacheDir>/updates/` 中非目标版本的历史 APK/临时文件，避免占用手机存储。

#### 5.5.4 客户端交互流程（`lib/main.dart`、`lib/tools_page.dart`）
- **启动静默检查（用户已确认）**：`Home.initState` 后延迟异步触发（不阻塞主界面加载）；仅当 Android、已配置 `UPDATE_BASE_URL` 且 `update.autoCheck == '1'` 时发起带 `If-None-Match` 的轻量条件请求（关闭自动检查时零网络请求；网络异常静默吞掉不影响离线修谱）。
  - 若命中 `hasUpdate == true`：
    - `forceUpdate == true`：无视 `update.lastPromptAt` 与 `update.ignoredCode`，立即弹出强制更新对话框（杀进程重开也会再次拦截）。
    - `forceUpdate == false`：若 `versionCode == ignoredCode` 或距 `update.lastPromptAt` 不足 12 小时则静默不弹窗；否则弹窗并记录本次 `update.lastPromptAt`。
- **「更多」页面入口**（`lib/tools_page.dart`，仅 Android 且已配置更新源时显示「应用更新」面板）：
  - **检查更新**：显示当前版本号与构建号（如 `当前版本 5.0.0 (50) · 正式版`），点击立即检查并提示结果。
  - **启动时自动检查更新**：开关，尊重离线使用偏好。
  - **更新通道**：在「正式版」与「体验版（Beta）」间切换（切换为体验版时弹出风险提示说明）。
- **更新弹窗设计**：
  - 展示新版本号、构建号、通道标签（Beta 标明）、安装包大小与完整更新日志。
  - **单机数据安全提示**：内置一句提醒“升级为覆盖安装，建议先导出一次备份”，并提供一个「先导出备份」轻量按钮（直接复用现有 `导出备份` 流程，导完回到升级提示或再点检查更新）。
  - **非强制更新按钮**：`忽略此版本` / `稍后再说` / `立即更新`。
  - **强制更新按钮**：不可点空白处或返回键关闭（`PopScope(canPop: false)`），保留 `先导出备份` 与 `立即更新`（保证即便强制升级，用户依然能先救出本地数据！）。
  - **下载与安装阶段**：弹窗内展示实时进度条、已下载/总大小和 `取消` 按钮；校验通过后检查 `canInstallPackages`：若无权限，明确提示并引导跳转系统“允许安装未知应用”设置页，返回后点击「继续安装」即可直接复用已校验的本地 APK 拉起系统安装器（无需重下）。

---

## 6. 已确认决策与设计者暂定默认项清单

### 6.1 已与你确认的核心决策
1. **前台 `beta` 可见性**：前台 `/software` 和 `/software/{slug}` 仅展示 `stable` 正式版；`beta` 版本保持 `is_visible = TRUE` 供 App 体验版通道端内检查与下载。
2. **外链自动更新策略**：支持外链参与自动更新，但开启 `updateEnabled = true` 时后端强制要求 `https://`、64 位 `sha256` 和正整数 `versionCode`；客户端逐跳处理重定向并严禁 HTTPS → HTTP 协议降级。
3. **冷启动检查与节流**：开启「启动自动检查」时，每次冷启动发轻量 `If-None-Match` (ETag) 条件请求（无更新返回 304），仅对普通更新弹窗做 12 小时节流，强制更新下次打开立刻生效；关闭自动检查则零网络请求。

### 6.2 设计者暂定的其余默认项（请审阅时一并核对）
1. **重复 `version_code` 策略**：同一 `(app_id, platform, arch, channel)` 下禁止上传重复 `version_code`（返回 400），避免更新检测歧义。
2. **CLI 脚本推包默认推送状态**：通过脚本推送到 `beta` 通道时默认 `updateEnabled = true`（方便马上在测试机验证）；直接推到 `stable` 通道时默认 `updateEnabled = false`（需在后台核对后一键开启推送，或命令行显式传 `-UpdateEnabled`）。
3. **Android 包体形态**：默认打包通用 Release APK（`universal`），后续若需要进一步压体积可再启 `--split-per-abi`（后端架构匹配已原生支持按 ABI 优先回退）。
4. **应用包名绑定方式**：`software_apps.package_name` 留空时允许上传 APK，不静默自动写回，由管理员在软件信息中显式绑定 `cn.jiapu.jiapu` 后触发强校验。

---

## 7. 留给实现者决定的细节（What's Left to the Builder）

- Rust 端 APK AXML 二进制清单解析的具体实现方式（使用轻量手写解析器或引入已审计的 pure-Rust crate，只要满足 `package_name`、`version_name`、`version_code` 与 `lib/` ABI 提取及完整单元测试即可）。
- `jygyt_web` 管理台表单项的具体视觉排布、Badge 配色与微交互（遵循仓库现有 Shadcn Admin / `ui-craft` 风格）。
- `jiapu-app` 更新对话框的细节排版、错误文案润色，以及 `cargo test`、`flutter test`、前端 TypeScript 编译检查的测试拆分。
- 本地 `.env.publish` 示例模板 `.env.publish.example` 的字段注释格式。
