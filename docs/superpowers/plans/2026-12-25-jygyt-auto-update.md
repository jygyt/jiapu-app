# Public App Update Platform (`jygyt_web`) & `jiapu-app` Auto-Update Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn `jygyt_web` into a reusable public App Update Platform (with multi-channel `stable`/`beta` delivery, APK manifest auto-parsing, CI publish tokens, admin controls, and complete third-party integration documentation) and integrate `jiapu-app` as the first signed-release Android client with in-app verified overwrite updates.

**Architecture:** `jygyt_web` extends its existing `software_apps` / `software_releases` tables via SQLx migration `0005_app_updates.sql`, adds pure-Rust APK AXML parsing and update-matching services, exposes `GET /api/public/software/{slug}/check-update` and Bearer-authenticated `POST /api/publish/software/{slug}/releases` (excluded from `SaTokenLayer` and allowed 513 MiB unbuffered uploads in Nginx), and enhances Shadcn Admin + standalone integration docs. `jiapu-app` enforces a real release keystore in Gradle, extends `build-android.ps1` for one-command release publishing, adds local SQLite `app_pref` storage + minimal `MethodChannel("jiapu/device")` install primitives, and implements `lib/updater.dart` (Dart `HttpClient` + ETag/304 + hop-by-hop safe redirects + Range resume + SHA-256 verification) wired into Flutter UI.

**Tech Stack:**
- `jygyt_web` backend: Rust 2024, Axum 0.8, SQLx 0.8 (PostgreSQL 16), `zip` 2 (deflate), `sha2`, `rand_core`, `sa-token-plugin-axum`
- `jygyt_web` frontend & proxy: React 19, TypeScript 5.7, Vite 6, TanStack Query/Router, Zod, React Hook Form, Tailwind CSS v4, Nginx
- `jiapu-app`: Flutter (Dart `>=3.5.0 <4.0.0`), `sqflite` / `sqflite_common_ffi`, `crypto`, Kotlin (`MainActivity.kt`), Gradle Kotlin DSL, PowerShell 5.1

**Spec:** [2026-12-25-jygyt-auto-update-design.md](file:///c:/Users/yunzai/gitSpace/jiapu-app/docs/superpowers/specs/2026-12-25-jygyt-auto-update-design.md)

## Global Constraints

- **Two-repository scope & dirty tree preservation:** `c:\Users\yunzai\gitSpace\jygyt_web` has pre-existing uncommitted user edits; NEVER run `git add -A`, `git checkout`, or `git reset` there. Stage only files explicitly created or modified by the current task (or leave commits to explicit task paths).
- **Public platform generality:** `jygyt_web` must stay app-agnostic and platform-agnostic (`android`, `ios`, `windows`, `macos`, `linux`, `all`), with APK auto-parsing applied only when uploading `.apk` files. Complete third-party onboarding docs live in `jygyt_web/docs/APP_UPDATE_INTEGRATION.md` and are linked from `jygyt_web/README.md`.
- **Portal vs beta isolation:** `GET /api/public/software` and `GET /api/public/software/{slug}` return ONLY `channel = 'stable'` visible releases. `beta` rows stay `is_visible = TRUE` so `check-update?channel=beta` and `GET /api/public/downloads/{release_id}` serve them; setting `is_visible = FALSE` blocks both.
- **External release security:** External releases (`source_type = 'external'`) default to `update_enabled = FALSE`. Enabling `update_enabled = TRUE` requires `https://` URL, 64-hex `sha256`, positive `version_code`, and no duplicate `version_code` in the slot. `check-update` additionally filters `LENGTH(sha256) = 64` and `file_path ILIKE 'https://%'` for external records.
- **Minimal Flutter dependencies:** Do NOT add third-party HTTP/downloader/updater packages to `jiapu-app/pubspec.yaml`; use Dart `dart:io` `HttpClient`, existing `package:crypto`, SQLite `app_pref`, and existing `MethodChannel("jiapu/device")`.
- **Release signing non-negotiable:** `jiapu-app` `assembleRelease` MUST fail if release keystore credentials are missing; NEVER silently fall back to debug signing. Never commit `android/key.properties`, `*.jks`, `*.keystore`, or `.env.publish`.
- **Client privacy & data safety:** Zero network requests when `UPDATE_BASE_URL` is empty or `update.autoCheck == '0'`. Release builds reject `http://` unless `ALLOW_HTTP_UPDATE=true`. Download verifies full SHA-256 before install and reminds users to export backup before overwrite install (including on forced updates).

## Review Focus

1. **APK AXML string pool encoding & resource-ID attributes (Task 1):** Real AAPT2 APKs use UTF-8 (`flags & 0x100`) or UTF-16 string pools and match `android:versionCode` / `android:versionName` by resource ID (`0x0101021b` / `0x0101021c`), with integer values stored in typed data rather than string pool. Task 1 tests pin both UTF-8 and UTF-16 AXML payloads plus ABI detection and malformed archive rejection.
2. **Version-first selection, cross-version `forceUpdate` propagation, and `beta` following newer `stable` (Task 2):** Older exact-ABI `arm64` must not shadow newer `universal`; skipping an intermediate `forceUpdate` version must still produce `forceUpdate: true`; beta testers on `v51-beta` must receive `v52-stable`. Task 2 tests pin all three.
3. **Upload duplicate `version_code` & external release guard bypass on `PUT`/`promote` (Task 2):** Updating or promoting an existing external release to `updateEnabled = true` without `https://` or 64-hex `sha256`, or creating duplicate `version_code` in the same `(app_id, platform, LOWER(arch), channel)` slot, must return `400`. Task 2 tests pin these validators.
4. **Hop-by-hop redirect HTTPS→HTTP downgrade, Range `200`/`416` handling, and corrupted download cleanup (Task 7):** Following `307` redirects must reject `https://` → `http://` downgrades, re-send `Range` headers across hops, truncate on `200` (not append), reset on `416`, and delete any file failing SHA-256. Task 7 tests pin all cases against a real local `HttpServer`.
5. **Stale ETag across channel/version changes and `forceUpdate` relaunch enforcement (Task 7 & Task 8):** Switching `stable` ↔ `beta` or bumping `versionCode` must invalidate cached ETag so `304` never returns stale channel data; killing and reopening after a `forceUpdate` prompt must still re-block (never suppressed by 12h `lastPromptAt` or `ignoredCode`). Task 7 and Task 8 tests pin these behaviors.

---

## File Structure Overview

### `jygyt_web` (`c:\Users\yunzai\gitSpace\jygyt_web`)
- `backend/migrations/0005_app_updates.sql` — Add `package_name` to `software_apps`, update columns + lookup index to `software_releases`, create `publish_tokens`.
- `backend/Cargo.toml` — Add `zip` crate (`deflate` feature only).
- `backend/src/models/software.rs` — Extend `SoftwareApp`, `SoftwareRelease`, request DTOs; add `CheckUpdateResponse`, `PromoteReleaseRequest`, `PublishTokenInfo`, `CreatePublishTokenRequest`, `CreatePublishTokenResponse`.
- `backend/src/services/apk_parser.rs` — Parse `.apk` ZIP `AndroidManifest.xml` (AXML) + `lib/<abi>/` entries.
- `backend/src/services/update_check.rs` — ABI normalization, candidate selection, cross-version `forceUpdate` logic, external release / package-name validators.
- `backend/src/services/software.rs` — Channel-aware helpers and validation utilities.
- `backend/src/auth/mod.rs` — Exclude `/api/publish/**` from `SaTokenLayer`; add Publish Token generation, SHA-256 hashing, and `PublishTokenAuth` Axum extractor.
- `backend/src/routes/software.rs` — Channel-aware `ensure_latest_for_slot`, `stable`-only portal queries, APK auto-parse in shared upload ingest helper, `check-update` endpoint, `promote` endpoint, external release guards.
- `backend/src/routes/publish.rs` — `/api/admin/publish-tokens` CRUD + `/api/publish/software/{slug}/releases` CI upload endpoint.
- `backend/src/routes/mod.rs` — Mount `publish::routes()`.
- `frontend/nginx.conf` — Add 513m unbuffered upload location for `/api/publish/software/{slug}/releases`.
- `frontend/admin/src/lib/api.ts` — Add new fields, `checkPublicUpdate`, `promoteRelease`, and publish token API calls.
- `frontend/admin/src/features/software/UpdateIntegrationCard.tsx` — Copyable `check-update` URL, CI `curl` push template, and live check-update simulator.
- `frontend/admin/src/features/software/SoftwareAppSheet.tsx` — Add optional `packageName` field.
- `frontend/admin/src/features/software/SoftwareReleasesSheet.tsx` — Add `versionCode`, `channel`, `updateEnabled`, `forceUpdate`, `minSupportedCode`, external-mode guards, inline toggle, and `beta → stable` promote button.
- `frontend/admin/src/features/settings/PublishTokensSection.tsx` — Token creation (one-time plaintext reveal), listing, and revocation.
- `frontend/admin/src/pages/SettingsPage.tsx` & `SoftwarePage.tsx` — Mount `PublishTokensSection` in Security tab and add quick shortcut from SoftwarePage.
- `frontend/portal/src/types/portal.ts` — Add optional `versionCode` / `channel` typing to keep portal TypeScript clean.
- `docs/APP_UPDATE_INTEGRATION.md` & `README.md` — Complete third-party App integration guide and top-level link.

### `jiapu-app` (`c:\Users\yunzai\gitSpace\jiapu-app`)
- `lib/storage.dart` — Add `app_pref` SQLite table and `getPref` / `setPref` helpers.
- `android/app/src/main/res/xml/file_paths.xml` — `FileProvider` `cache-path` limited to `updates/`.
- `android/app/src/main/AndroidManifest.xml` — Add `INTERNET`, `REQUEST_INSTALL_PACKAGES`, and `FileProvider`.
- `android/app/src/main/kotlin/cn/jiapu/jiapu/MainActivity.kt` — Extend `jiapu/device` with `appInfo`, `canInstallPackages`, `openInstallPermission`, `installApk`.
- `android/app/build.gradle.kts`, `.gitignore`, `android/key.properties.example`, `.env.publish.example`, `build-android.ps1`, `README.md` — Mandatory release signing config, build & `-Publish` pipeline, migration & keystore docs.
- `lib/updater.dart` — Core updater client (`AppUpdater`, ETag caching, Range resume, safe redirects, SHA-256 verification, cache GC).
- `lib/update_ui.dart`, `lib/main.dart`, `lib/tools_page.dart` — Startup silent check, update/download/permission dialogs with backup shortcut, and「应用更新」settings panel.
- `test/store_test.dart`, `test/updater_test.dart`, `test/update_ui_test.dart` — Full unit and widget coverage.

---

## Phase 1: `jygyt_web` — Public App Update Platform

### Task 1: Database Migration, Extended Models & APK Manifest Parser (`jygyt_web` backend)

**Files:**
- Create: `c:\Users\yunzai\gitSpace\jygyt_web\backend\migrations\0005_app_updates.sql`
- Create: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\services\apk_parser.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\Cargo.toml`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\services\mod.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\models\software.rs`
- Test: inline `#[cfg(test)] mod tests` in `apk_parser.rs`

**Interfaces:**
- Consumes: `crate::error::{AppError, AppResult}`
- Produces:
  - Migration `0005_app_updates.sql`:
    - `software_apps.package_name VARCHAR(255)`
    - `software_releases.{version_code INT, channel VARCHAR(16) NOT NULL DEFAULT 'stable', update_enabled BOOLEAN NOT NULL DEFAULT TRUE, force_update BOOLEAN NOT NULL DEFAULT FALSE, min_supported_code INT}`
    - `idx_software_releases_update_lookup`
    - `publish_tokens(id, name, app_id, token_prefix, token_hash, created_by, last_used_at, expires_at, is_revoked, created_at)`
  - `apk_parser::ApkMetadata { pub package_name: String, pub version_name: String, pub version_code: i32, pub detected_arch: String, pub abis: Vec<String> }`
  - `apk_parser::parse_apk_file(path: &Path) -> AppResult<ApkMetadata>`
  - `models::software`: updated `SoftwareApp` (`package_name: Option<String>`), `SoftwareRelease` (`version_code: Option<i32>`, `channel: String`, `update_enabled: bool`, `force_update: bool`, `min_supported_code: Option<i32>`), updated `UpsertSoftwareAppRequest` / `CreateExternalReleaseRequest` / `UpdateReleaseRequest`, plus `CheckUpdateResponse` (`hasUpdate`, `forceUpdate`, `channel`, `latestVersion`, `versionCode`, `minSupportedCode`, `platform`, `arch`, `releaseId`, `fileName`, `fileSize`, `sha256`, `changelog`, `downloadPath`, `publishedAt`), `PromoteReleaseRequest`, `PublishTokenInfo` (`id`, `name`, `appId`, `appName`, `tokenPrefix`, `lastUsedAt`, `expiresAt`, `isRevoked`, `createdAt`), `CreatePublishTokenRequest` (`name`, `appId`, `expiresInDays`), `CreatePublishTokenResponse` (`info` flattened + `token`).

- [ ] **Step 1: Add `zip` dependency and create `0005_app_updates.sql`**
  - In `jygyt_web/backend/Cargo.toml`, add `zip = { version = "2", default-features = false, features = ["deflate"] }`.
  - Write `jygyt_web/backend/migrations/0005_app_updates.sql` with all columns, `CHECK` constraints (`version_code IS NULL OR version_code > 0`, `channel IN ('stable', 'beta')`, `min_supported_code IS NULL OR min_supported_code > 0`), `idx_software_releases_update_lookup`, and `publish_tokens` table + `idx_publish_tokens_app`.

- [ ] **Step 2: Write failing unit tests in `backend/src/services/apk_parser.rs`**
  - Register `pub mod apk_parser;` in `backend/src/services/mod.rs`.
  - Write helper to build synthetic ZIP bytes containing a binary AXML `AndroidManifest.xml` and optional `lib/<abi>/libapp.so` entries, plus tests:
    - `parses_utf8_axml_and_single_arm64_abi`: asserts `package_name == "cn.jiapu.jiapu"`, `version_name == "5.1.0"`, `version_code == 51`, `detected_arch == "arm64"`.
    - `parses_utf16_axml_and_multi_abi_as_universal`: encodes UTF-16 string pool + `lib/arm64-v8a/liba.so` + `lib/armeabi-v7a/liba.so`, asserts `detected_arch == "universal"` and `version_code == 52`.
    - `detects_armv7_x64_and_no_native_libs`: verifies `armeabi-v7a` → `"armv7"`, `x86_64` → `"x64"`, no `lib/` → `"universal"`.
    - `rejects_non_zip_or_missing_manifest_or_zero_version_code`: asserts `Err(AppError::BadRequest(_))`.

- [ ] **Step 3: Run failing test**
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\backend`: `cargo test apk_parser`
  - Expected: FAIL (`unimplemented!()` or compile error before implementation).

- [ ] **Step 4: Implement `parse_apk_file` and update `models/software.rs`**
  - In `apk_parser.rs`, implement `parse_apk_file(path: &Path) -> AppResult<ApkMetadata>`:
    - Open ZIP archive with `zip::ZipArchive`, cap `AndroidManifest.xml` read size (e.g. 4 MiB) to prevent zip-bomb DoS.
    - Parse AXML chunks: header (`0x0003`), string pool (`0x0001`, supporting both UTF-8 `flags & 0x100` and UTF-16LE), optional XML resource map (`0x0180`), and first `START_ELEMENT` (`0x0102`) for `<manifest>`.
    - Read `package` (name `"package"`), `versionName` (resource ID `0x0101021c` or name `"versionName"`), `versionCode` (resource ID `0x0101021b` or name `"versionCode"`, supporting `TYPE_INT_DEC` `0x10`, `TYPE_INT_HEX` `0x11`, and string fallback), and check `versionCodeMajor` (`0x01010576`, reject if non-zero so `i32` never overflows silently).
    - Scan ZIP entry names for `lib/<abi>/*.so` and compute `detected_arch`.
  - Update `backend/src/models/software.rs` with the exact camelCase-serialized structs listed in Interfaces.

- [ ] **Step 5: Run tests to verify pass**
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\backend`: `cargo test apk_parser`
  - Expected: all `apk_parser` tests PASS.

- [ ] **Step 6: Verify compilation & stage only Task 1 files**
  - Run `cargo test --no-run` (note: Task 2 will update `routes/software.rs` for new struct fields; keep default/compatible compile or complete Task 2 right after before committing if `routes/software.rs` constructs `SoftwareApp`/`SoftwareRelease`). If Task 1 compiles cleanly with `models/software.rs` updates, run `cargo test`.

---

### Task 2: Update-Check Engine, Channel Slots, External Release Guards & Promote API (`jygyt_web` backend)

**Files:**
- Create: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\services\update_check.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\services\mod.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\services\software.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\routes\software.rs`
- Test: inline `#[cfg(test)] mod tests` in `update_check.rs` and `routes/software.rs`

**Interfaces:**
- Consumes: `apk_parser::parse_apk_file`, `models::software::*`, `routes::public::{compute_etag, etag_matches}`
- Produces:
  - `update_check::normalize_arch(raw: &str) -> String` (`arm64-v8a`/`aarch64` → `"arm64"`, `armeabi-v7a`/`armeabi` → `"armv7"`, `x86_64`/`amd64` → `"x64"`, `universal`/`any` preserved lowercase)
  - `update_check::parse_arch_list(raw: Option<&str>) -> Vec<String>`
  - `update_check::validate_channel(raw: &str) -> AppResult<&str>` (`"stable"` | `"beta"`)
  - `update_check::validate_optional_package_name(raw: Option<String>) -> AppResult<Option<String>>`
  - `update_check::validate_external_update_policy(url: &str, sha256: &str, version_code: Option<i32>, update_enabled: bool) -> AppResult<()>`
  - `update_check::select_update(candidates: &[SoftwareRelease], platform: &str, requested_arches: &[String], current_version_code: i32, channel: &str) -> CheckUpdateResponse`
  - `routes::software::ingest_uploaded_release(state: &AppState, app_id: i64, multipart: Multipart, defaults: UploadDefaults) -> AppResult<SoftwareRelease>` (shared by admin upload and Task 3 publish upload!)
  - HTTP routes:
    - `GET /api/public/software/{slug}/check-update?platform=...&versionCode=...&arch=...&channel=...`
    - `POST /api/admin/software/releases/{release_id}/promote`
    - Updated `GET /api/public/software` & `GET /api/public/software/{slug}` (strictly `r.channel = 'stable'`)
    - Updated admin app & release CRUD routes supporting all new fields.

- [ ] **Step 1: Write failing unit tests in `backend/src/services/update_check.rs`**
  - Register `pub mod update_check;` in `backend/src/services/mod.rs`.
  - Write tests:
    - `normalizes_android_and_desktop_abis`: `arm64-v8a` → `arm64`, `armeabi-v7a` → `armv7`, `x86_64` → `x64`, comma list `arm64-v8a,armeabi-v7a` → `["arm64", "armv7"]`.
    - `prefers_higher_version_code_over_exact_arch`: candidates `[v51 arm64, v52 universal]`, request `arch=["arm64"], current=50` → selects `v52 universal`; when both are `v52`, selects `arm64` over `universal` over `any`.
    - `beta_channel_receives_newer_stable_but_stable_ignores_beta`: `stable` client on `50` ignores `51 beta`; `beta` client on `51 beta` receives `52 stable`.
    - `propagates_force_update_across_skipped_versions_and_min_supported_code`:
      - Case A: `v51 (force=true)` + `v52 (force=false)`, client on `50` → returns `v52` with `force_update == true`.
      - Case B: `v52 (force=false, min_supported_code=Some(51))`, client on `50` → `force_update == true`; client on `51` → `force_update == false`.
    - `excludes_external_releases_missing_https_or_sha256`: candidate with `source_type="external"` and empty `sha256` or `http://` URL is ignored so it never shadows valid releases.
    - `validates_external_update_policy_and_package_name`: rejects `update_enabled=true` with `http://`, short `sha256`, or `None` `version_code`; accepts when `update_enabled=false`; validates `cn.jiapu.jiapu` vs invalid package names.

- [ ] **Step 2: Run failing test**
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\backend`: `cargo test update_check`
  - Expected: FAIL.

- [ ] **Step 3: Implement `update_check.rs` and update `routes/software.rs`**
  - Implement all pure functions in `update_check.rs` to satisfy tests and spec Section 5.2.3.
  - In `routes/software.rs`:
    - Update `list_public_software` and `software_detail` SQL to filter `r.channel = 'stable'`. Keep `download_release` checking `r.is_visible = TRUE AND a.is_visible = TRUE` (so `beta` downloads work).
    - Update `ensure_latest_for_slot` to scope by `(app_id, platform, LOWER(arch), channel)`.
    - Extract shared `pub struct UploadDefaults` + `pub async fn ingest_uploaded_release(...)`:
      - Parses multipart fields (`version`, `versionCode`, `platform`, `arch`, `channel`, `changelog`, `isLatest`, `isVisible`, `updateEnabled`, `forceUpdate`, `minSupportedCode`, `file`).
      - When uploaded filename ends with `.apk`, calls `tokio::task::spawn_blocking(move || parse_apk_file(&disk_path))`: enforces `app.package_name` match if set, fills/cross-checks `version` (stripping optional leading `v`/`V`), `version_code`, `arch` (`auto` or omitted → `detected_arch`), and defaults `platform = "android"`.
      - Inside locked app transaction, checks no visible release with same `(app_id, platform, LOWER(arch), channel, version_code)` exists when `version_code.is_some()` (returns `400` on duplicate).
      - Inserts release and runs `commit_release`.
    - Update `create_external_release` (default `update_enabled = false`, call `validate_external_update_policy` and duplicate `version_code` check) and `update_release` (same validation when editing fields/channel/external `update_enabled`, refresh old slot if `platform`/`arch`/`channel` changed).
    - Add `check_update` handler at `GET /api/public/software/{slug}/check-update` using `software_links`, `select_update`, and `build_etag_json_response`.
    - Add `promote_release` handler at `POST /api/admin/software/releases/{release_id}/promote` (validates release is `beta`, checks duplicate `version_code` in `stable`, validates external policy if `source_type == "external"` and `update_enabled`, atomically switches to `stable`, sets `is_latest = true`, `is_visible = true`, refreshes both `beta` and `stable` slots).
    - Update `create_software_app` & `update_software_app` for `package_name`.

- [ ] **Step 4: Run full Rust test suite**
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\backend`: `cargo test`
  - Expected: ALL tests PASS with zero compiler warnings on touched modules.

---

### Task 3: Publish API Tokens & Nginx Streaming Upload Route (`jygyt_web` backend + proxy)

**Files:**
- Create: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\routes\publish.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\auth\mod.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\backend\src\routes\mod.rs`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\nginx.conf`
- Test: inline `#[cfg(test)] mod tests` in `auth/mod.rs` and `routes/publish.rs`

**Interfaces:**
- Consumes: `routes::software::{ingest_uploaded_release, UploadDefaults}`, `models::software::{PublishTokenInfo, CreatePublishTokenRequest, CreatePublishTokenResponse}`, `auth::AdminUser`
- Produces:
  - `auth::generate_publish_token() -> (String, String, String)` (`(plaintext "jyg_pub_<64hex>", prefix 12 chars, sha256_hex)`)
  - `auth::hash_publish_token(raw: &str) -> String`
  - `auth::extract_bearer_token(headers: &HeaderMap) -> Option<&str>`
  - `auth::PublishTokenAuth { pub token_id: i64, pub app_id: Option<i64>, pub name: String }` (Axum `FromRequestParts<AppState>`)
  - `routes::publish::routes() -> Router<AppState>`:
    - `GET /api/admin/publish-tokens`
    - `POST /api/admin/publish-tokens`
    - `DELETE /api/admin/publish-tokens/{id}`
    - `POST /api/publish/software/{slug}/releases` (with `DefaultBodyLimit::max(MAX_RELEASE_UPLOAD_BYTES as usize + 1024 * 1024)`)
  - `nginx.conf`: `location ~ ^/api/publish/software/[A-Za-z0-9_-]+/releases$` with `client_max_body_size 513m`, `proxy_request_buffering off`, 600s timeouts.

- [ ] **Step 1: Write failing unit tests in `auth/mod.rs` and `routes/publish.rs`**
  - In `auth/mod.rs`:
    - `generates_high_entropy_publish_token_and_hashes_consistently`: verifies `plaintext.starts_with("jyg_pub_")`, length `72`, `prefix.len() == 12`, `hash_publish_token(&plaintext) == hash`, and two calls produce distinct tokens.
    - `extracts_bearer_token_case_insensitively_and_rejects_malformed`: tests `"Bearer jyg_pub_abc"`, `"bearer jyg_pub_abc"`, missing/empty/`Basic` headers.
    - `path_auth_excludes_publish_prefix`: asserts `build_path_auth_config()` excludes `"/api/publish/**"`.
  - In `routes/publish.rs`:
    - `default_update_enabled_is_true_for_beta_and_false_for_stable`: verifies `publish_upload_defaults("beta")` vs `publish_upload_defaults("stable")`.
    - `enforces_token_app_scope`: verifies `check_token_scope(Some(1), 1).is_ok()`, `check_token_scope(Some(1), 2)` → `Forbidden`, `check_token_scope(None, 2).is_ok()`.

- [ ] **Step 2: Run failing tests**
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\backend`: `cargo test publish`
  - Expected: FAIL.

- [ ] **Step 3: Implement Publish Token auth, routes, and Nginx block**
  - Update `auth/mod.rs`: exclude `"/api/publish/**"` in `build_path_auth_config()`, implement `generate_publish_token`, `hash_publish_token`, `extract_bearer_token`, and `PublishTokenAuth` extractor (checks `is_revoked = FALSE AND (expires_at IS NULL OR expires_at > NOW())`, updates `last_used_at = NOW()`).
  - Create `routes/publish.rs` implementing admin token CRUD + `POST /api/publish/software/{slug}/releases` resolving `slug` via `software_links`, enforcing `check_token_scope`, and delegating to `ingest_uploaded_release`.
  - Mount `.merge(publish::routes())` in `routes/mod.rs`.
  - Update `frontend/nginx.conf`: add the 513m unbuffered upload `location` block right beside the admin release upload block.

- [ ] **Step 4: Run full Rust test suite**
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\backend`: `cargo test`
  - Expected: ALL tests PASS.

---

### Task 4: Admin UI Enhancements & Public Platform Integration Documentation (`jygyt_web` frontend + docs)

**Files:**
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\lib\api.ts`
- Create: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\features\software\UpdateIntegrationCard.tsx`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\features\software\SoftwareAppSheet.tsx`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\features\software\SoftwareReleasesSheet.tsx`
- Create: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\features\settings\PublishTokensSection.tsx`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\router.tsx`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\pages\SettingsPage.tsx`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin\src\pages\SoftwarePage.tsx`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\frontend\portal\src\types\portal.ts`
- Create: `c:\Users\yunzai\gitSpace\jygyt_web\docs\APP_UPDATE_INTEGRATION.md`
- Modify: `c:\Users\yunzai\gitSpace\jygyt_web\README.md`

**Interfaces:**
- Consumes: Task 1–3 backend endpoints (`/api/public/software/{slug}/check-update`, `/api/admin/software/...`, `/api/admin/software/releases/{id}/promote`, `/api/admin/publish-tokens`, `/api/publish/software/{slug}/releases`).
- Produces:
  - `adminApi`: `checkPublicUpdate(slug, params)`, `promoteRelease(releaseId, body)`, `listPublishTokens()`, `createPublishToken(body)`, `revokePublishToken(id)` + extended `SoftwareApp` / `SoftwareRelease` interfaces.
  - `docs/APP_UPDATE_INTEGRATION.md`: Standalone public App Update Platform integration manual for any third-party app (Android/Flutter, Windows/macOS/Linux Desktop, CI/CD).

- [ ] **Step 1: Extend TypeScript API types and methods**
  - Update `frontend/admin/src/lib/api.ts` with `packageName`, `versionCode`, `channel`, `updateEnabled`, `forceUpdate`, `minSupportedCode`, `CheckUpdateResult`, `PublishTokenInfo`, `CreatedPublishToken`, and the new API methods.
  - Update `frontend/portal/src/types/portal.ts` with optional `versionCode?: number | null` and `channel?: 'stable' | 'beta'`.

- [ ] **Step 2: Build `UpdateIntegrationCard.tsx` and enhance `SoftwareAppSheet.tsx` & `SoftwareReleasesSheet.tsx`**
  - `SoftwareAppSheet.tsx`: add optional「应用包名 / Android Application ID」input (`packageName`) with helper copy explaining `.apk` package enforcement.
  - `UpdateIntegrationCard.tsx`: collapsible card at top of `SoftwareReleasesSheet` showing:
    - Platform-agnostic onboarding summary (`slug`, `check-update` URL template with one-click copy, `curl` CI push command template with one-click copy).
    - Live simulator: platform selector, channel (`stable`/`beta`), arch input, current `versionCode` input, "测试检查" button calling `adminApi.checkPublicUpdate`, rendering status badges (`有更新`/`已是最新`/`强制更新` + target version/downloadPath/sha256).
  - `SoftwareReleasesSheet.tsx`:
    - Publish form: add `versionCode` (optional for `.apk` auto-extract), `channel` (`stable`/`beta`), `updateEnabled` switch (defaults `true` for local, `false` for external; when external + `updateEnabled`, client-side validates `https://`, 64-hex `sha256`, and positive `versionCode`), `forceUpdate` switch, optional `minSupportedCode`; allow `version` empty when `.apk` file is selected (auto-filled by server).
    - Release list: display `#versionCode`, `Beta`/`正式` badge, `强制更新` badge, quick `updateEnabled` toggle switch, one-click「晋升正式版」button on `beta` rows (with confirm dialog), and inline edit fields for all new columns.

- [ ] **Step 3: Build `PublishTokensSection.tsx` and wire into `SettingsPage.tsx` & `SoftwarePage.tsx`**
  - `PublishTokensSection.tsx`: form to create token (`name`, optional app dropdown from `adminApi.listSoftware`, optional expiry days), modal/banner revealing the one-time plaintext token with copy button, and table/list of existing tokens with prefix, bound app, last used time, status, and one-click revoke.
  - Export `settingsRoute` with `validateSearch` supporting optional `section` in `router.tsx`; mount `PublishTokensSection` in `SettingsPage.tsx` under the `security` tab and initialize `section` from `settingsRoute.useSearch().section`; add a subtle header link/button in `SoftwarePage.tsx` ("发布令牌") navigating to `/settings?section=security`.

- [ ] **Step 4: Write public integration guide `jygyt_web/docs/APP_UPDATE_INTEGRATION.md` and update `jygyt_web/README.md`**
  - Write `docs/APP_UPDATE_INTEGRATION.md` clearly structured for ANY external app author:
    1. 平台定位与快速接入 4 步清单（后台建软件 → 配 `slug`/可选包名 → 创建 Publish Token → 上传发版与客户端接入）。
    2. `GET /api/public/software/{slug}/check-update` 完整契约（Query 参数、ABI 归一化对照表、多通道 `stable`/`beta` 规则、跨版本强更与 `minSupportedCode` 判定、`ETag`/`If-None-Match` 304 机制、完整有更新/无更新/错误 JSON 示例）。
    3. `GET /api/public/downloads/{releaseId}` 下载规范（`Range` 断点续传、Nginx 零拷贝、外链 307 跳转安全要求与防 HTTPS→HTTP 降级、SHA-256 强制校验）。
    4. `POST /api/publish/software/{slug}/releases` CI/CD 一键发版协议（Bearer Token 鉴权与作用域、Multipart 全字段说明、`.apk` 自动解析行为、可直接复制的 `curl` / PowerShell / GitHub Actions 工作流示例）。
    5. 多端客户端对接建议（Android/Flutter、Windows/macOS/Linux 桌面端要点、版本构建号约定、Android 首次切换正式签名迁移说明、安全核对清单）。
  - Update `jygyt_web/README.md` with an "通用 App 自动更新平台" overview bullet and link to `docs/APP_UPDATE_INTEGRATION.md`.

- [ ] **Step 5: Verify TypeScript & Vite production builds**
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin`: `npm run typecheck; npm run build`
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\frontend\portal`: `npm run build`
  - Expected: zero TypeScript errors and clean Vite bundles.

---

## Phase 2: `jiapu-app` — Reference Client & Signed Release Pipeline

### Task 5: Local `app_pref` Table & Android Native Manifest / `MethodChannel` Extensions (`jiapu-app`)

**Files:**
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\lib\storage.dart`
- Create: `c:\Users\yunzai\gitSpace\jiapu-app\android\app\src\main\res\xml\file_paths.xml`
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\android\app\src\main\AndroidManifest.xml`
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\android\app\src\main\kotlin\cn\jiapu\jiapu\MainActivity.kt`
- Test: `c:\Users\yunzai\gitSpace\jiapu-app\test\store_test.dart`

**Interfaces:**
- Consumes: existing `LocalStore`, `MethodChannel('jiapu/device')`
- Produces:
  - `LocalStore.getPref(String key) -> Future<String?>`
  - `LocalStore.setPref(String key, String? value) -> Future<void>` (deletes row when `value == null`)
  - Android `jiapu/device` methods:
    - `appInfo` → `Map<String, Object?> { packageName, versionName, versionCode, abis, cacheDir }`
    - `canInstallPackages` → `bool`
    - `openInstallPermission` → `bool`
    - `installApk(String path)` → `bool` (validates path is inside `File(cacheDir, "updates").canonicalFile`, serves via `FileProvider` `${applicationId}.fileprovider`)

- [ ] **Step 1: Write failing `app_pref` test in `test/store_test.dart`**
  - Add test `'本机偏好表支持读写删除且不进入族谱备份'`: opens temp `LocalStore`, writes `setPref('update.channel', 'beta')`, verifies `getPref` returns `'beta'`, verifies `lib.backup()` / `lib.encode()` does not contain `'update.channel'`, deletes via `setPref('update.channel', null)`, verifies `getPref` returns `null`, reopens DB to verify persistence.

- [ ] **Step 2: Run failing test**
  - Run in `c:\Users\yunzai\gitSpace\jiapu-app`: `C:\opt\flutter\bin\flutter.bat test test/store_test.dart`
  - Expected: FAIL (`getPref` / `setPref` not defined).

- [ ] **Step 3: Implement `app_pref` and Android native primitives**
  - In `lib/storage.dart`: add `CREATE TABLE IF NOT EXISTS app_pref(key TEXT PRIMARY KEY, value TEXT NOT NULL)` inside `LocalStore.extra`, and implement `getPref` / `setPref`.
  - Create `android/app/src/main/res/xml/file_paths.xml` with `<cache-path name="updates" path="updates/" />`.
  - Update `android/app/src/main/AndroidManifest.xml`: add `INTERNET`, `REQUEST_INSTALL_PACKAGES`, and `androidx.core.content.FileProvider` (`${applicationId}.fileprovider`).
  - Update `MainActivity.kt`: implement `appInfo`, `canInstallPackages`, `openInstallPermission`, and `installApk` in the existing `jiapu/device` handler (guarding canonical path traversal under `cacheDir/updates` and handling Android 8+ `PackageInfoCompat.getLongVersionCode` / `API < 28` fallback cleanly).

- [ ] **Step 4: Run test to verify pass**
  - Run: `C:\opt\flutter\bin\flutter.bat test test/store_test.dart`
  - Expected: PASS.

---

### Task 6: Release Keystore Guard, Build & One-Command Publish Pipeline (`jiapu-app`)

**Files:**
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\android\app\build.gradle.kts`
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\.gitignore`
- Create: `c:\Users\yunzai\gitSpace\jiapu-app\android\key.properties.example`
- Create: `c:\Users\yunzai\gitSpace\jiapu-app\.env.publish.example`
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\build-android.ps1`
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\README.md`

**Interfaces:**
- Consumes: `jygyt_web` `POST /api/publish/software/{slug}/releases` (Task 3), Dart compile-time defines `UPDATE_BASE_URL`, `UPDATE_APP_SLUG`, `ALLOW_HTTP_UPDATE`.
- Produces:
  - Strict Gradle release signing from `android/key.properties` or env `JIAPU_KEYSTORE_PATH` / `JIAPU_KEYSTORE_PASSWORD` / `JIAPU_KEY_ALIAS` / `JIAPU_KEY_PASSWORD` (fails release tasks if missing).
  - `build-android.ps1` CLI:
    `.\build-android.ps1 [-Mode release|debug] [-UpdateBaseUrl <url>] [-AppSlug jiapu] [-AllowHttpUpdate] [-Publish] [-Channel beta|stable] [-UpdateEnabled $true|$false] [-ForceUpdate] [-MinSupportedCode <int>] [-Changelog <text>] [-ChangelogFile <path>]`

- [ ] **Step 1: Update `android/app/build.gradle.kts`, `.gitignore`, and example templates**
  - Load release signing properties from `android/key.properties` (with env overrides). Configure `signingConfigs.create("release")` when present. Add a `gradle.taskGraph.whenReady` (or `buildTypes.release` check) that throws `GradleException` with clear setup instructions whenever a release task runs without valid release keystore config — NEVER bind debug signing to `release`.
  - Update `.gitignore` to ignore `android/key.properties`, `*.jks`, `*.keystore`, `.env.publish`.
  - Create `android/key.properties.example` and `.env.publish.example`.

- [ ] **Step 2: Upgrade `build-android.ps1` and document in `README.md`**
  - Update `build-android.ps1` to support all parameters above, auto-load `.env.publish` if present, run `flutter pub get` & `flutter test --no-pub`, sync `android/local.properties`, run `flutter build apk --release` (or `--debug` when `-Mode debug`) with `--dart-define=UPDATE_BASE_URL=...` and `--dart-define=UPDATE_APP_SLUG=...` (and `--dart-define=ALLOW_HTTP_UPDATE=true` when requested), verify `aapt dump badging` matches `package: name='cn.jiapu.jiapu'`, `versionName`, and `versionCode`, copy to `release/jiapu-<version>-<mode>.apk` with SHA-256 check.
  - When `-Publish` is passed (require `-Mode release` unless explicitly allowed, refuse publishing debug APK): upload via `System.Net.Http.HttpClient` multipart stream with `Authorization: Bearer <token>` to `<publishUrl>/api/publish/software/<slug>/releases`, verify JSON `code == 0` and `data.sha256` matches local file hash, and print release summary.
  - Update `jiapu-app/README.md` with keystore generation (`keytool`), one-time migration note from legacy debug APK, and release/publish commands.

- [ ] **Step 3: Verify script syntax and release signing guard**
  - Parse-check `build-android.ps1` with `[System.Management.Automation.Language.Parser]::ParseFile(...)` (zero syntax errors).
  - Run `C:\opt\gradle-9.5.0\bin\gradle.bat -p android assembleRelease --dry-run` (with `JAVA_HOME`/`ANDROID_HOME` set and no `key.properties`) and confirm Gradle fails loudly with the expected missing-keystore message (never silently uses debug signing).

---

### Task 7: Core Dart Updater Service (`lib/updater.dart`) & Network/Security Unit Tests (`jiapu-app`)

**Files:**
- Create: `c:\Users\yunzai\gitSpace\jiapu-app\lib\updater.dart`
- Create: `c:\Users\yunzai\gitSpace\jiapu-app\test\updater_test.dart`

**Interfaces:**
- Consumes: `LocalStore.getPref` / `LocalStore.setPref` (Task 5), `jygyt_web` `GET /api/public/software/{slug}/check-update` & `GET /api/public/downloads/{releaseId}` (Task 2).
- Produces (`lib/updater.dart`):
  - `class UpdateConfig { final String baseUrl; final String slug; final bool allowHttp; bool get enabled; static UpdateConfig fromEnvironment({bool isRelease}); }`
  - `class DeviceAppInfo { final String packageName; final String versionName; final int versionCode; final List<String> abis; final String cacheDir; }`
  - `class UpdateReleaseInfo { final bool hasUpdate; final bool forceUpdate; final String channel; final String? latestVersion; final int? versionCode; final int? minSupportedCode; final int? releaseId; final String? fileName; final int fileSize; final String sha256; final String changelog; final String? downloadPath; }`
  - `class UpdateCheckOutcome { final UpdateReleaseInfo info; final bool fromCache304; final bool shouldPrompt; }`
  - `class AppUpdater`:
    - `Future<bool> autoCheckEnabled()` / `Future<void> setAutoCheckEnabled(bool on)`
    - `Future<String> channel()` / `Future<void> setChannel(String channel)` (invalidates cached ETag)
    - `Future<void> ignoreVersion(int versionCode)`
    - `Future<void> markPrompted(DateTime now)`
    - `Future<UpdateCheckOutcome> check({required DeviceAppInfo app, required bool manual, DateTime? now})`
    - `Future<File> downloadAndVerify({required UpdateReleaseInfo info, required Directory cacheDir, void Function(int received, int total)? onProgress, CancelToken? cancel})`
    - `Future<void> cleanupStaleFiles(Directory cacheDir, {int? keepReleaseId})`

- [ ] **Step 1: Write failing unit tests in `test/updater_test.dart`**
  - Spin up real loopback `HttpServer` fixtures and temp `LocalStore` + temp cache directory, covering:
    1. `check_parses_200_and_reuses_304_etag_cache`: first call gets 200 with ETag `"abc"`, second call sends `If-None-Match: "abc"` and receives `304`, returning `fromCache304 == true` and identical release info.
    2. `channel_switch_and_version_bump_invalidate_etag`: switching `stable` → `beta` or bumping `app.versionCode` omits stale `If-None-Match`.
    3. `throttle_and_ignored_version_are_bypassed_by_force_update`:
       - Non-force update sets `shouldPrompt == false` within 12h of `markPrompted`, and `false` when `versionCode == ignoredCode`.
       - `forceUpdate == true` returns `shouldPrompt == true` even inside 12h window AND even if `ignoredCode` matches.
    4. `release_mode_rejects_http_base_url_and_redirect_downgrade`:
       - `UpdateConfig(baseUrl: 'http://example.com', allowHttp: false)` throws security error.
       - Download receiving `307 Location: http://...` when `allowHttp == false` fails with downgrade error before writing file.
    5. `download_supports_307_redirect_range_206_resume_200_truncate_416_reset_and_sha256_verify`:
       - Pre-populate partial `.part` file, verify `Range: bytes=<n>-` is sent across `307` hop and `206` appends cleanly to pass SHA-256 and rename to `.apk`.
       - Server ignoring `Range` (returning `200`) truncates `.part` instead of doubling file size.
       - Server returning `416` deletes stale `.part` and retries full download.
       - Mismatched `sha256` deletes corrupt file and throws verification error.
    6. `cleanup_removes_old_apk_and_part_files_only`: keeps target release file and removes older ones.

- [ ] **Step 2: Run failing tests**
  - Run: `C:\opt\flutter\bin\flutter.bat test test/updater_test.dart`
  - Expected: FAIL (`updater.dart` does not exist yet).

- [ ] **Step 3: Implement `lib/updater.dart`**
  - Implement all classes and methods above using `dart:io` `HttpClient` (8s timeout on check, 30s idle timeout on download, `followRedirects = false` with max 5 hops, strict `downloadPath.startsWith('/api/public/downloads/')`, streaming `sha256` via `crypto` `ChunkedConversionSink`, atomic rename `.part` → `.apk`).

- [ ] **Step 4: Run tests to verify pass**
  - Run: `C:\opt\flutter\bin\flutter.bat test test/updater_test.dart`
  - Expected: ALL tests PASS.

---

### Task 8: Flutter UI Integration & Widget Tests (`jiapu-app`)

**Files:**
- Create: `c:\Users\yunzai\gitSpace\jiapu-app\lib\update_ui.dart`
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\lib\main.dart`
- Modify: `c:\Users\yunzai\gitSpace\jiapu-app\lib\tools_page.dart`
- Create: `c:\Users\yunzai\gitSpace\jiapu-app\test\update_ui_test.dart`

**Interfaces:**
- Consumes: `lib/updater.dart` (Task 7), `device` `MethodChannel('jiapu/device')` (Task 5), `_HomeState.menu('导出备份')`, `_HomeState.toast`, `_HomeState.panel`.
- Produces (`lib/update_ui.dart`, `part of 'main.dart';`):
  - `extension UpdateUi on _HomeState`:
    - `Future<void> startupUpdateCheck()` (called once asynchronously from `initState` when Android & updater enabled & `autoCheck == true`)
    - `Future<void> checkForUpdate({bool manual = true})`
    - `Future<void> toggleAutoUpdate(bool on)`
    - `Future<void> switchUpdateChannel()`
    - `Widget updatePanel()` (rendered in `toolsPage` only on Android when updater is configured, or injectable in tests)
  - Injectable test seams on `Home` (optional `AppUpdater? updater` and `Future<DeviceAppInfo> Function()? loadAppInfo` and `Future<bool> Function(String)? installApk`) so widget tests exercise every UI branch deterministically without Android channels.

- [ ] **Step 1: Write failing widget tests in `test/update_ui_test.dart`**
  - Test `'普通更新弹窗展示日志、备份入口并支持忽略此版本'`: renders update dialog, verifies changelog, version, file size, 「先导出备份」button, and tapping「忽略此版本」calls `ignoreVersion`.
  - Test `'强制更新弹窗禁止返回关闭但保留先导出备份与立即更新'`: verifies `PopScope(canPop: false)`, absence of「稍后再说」/「忽略此版本」, presence of「先导出备份」and「立即更新」.
  - Test `'下载进度弹窗兼容未知大小并支持取消与未授权权限引导'`: verifies indeterminate progress when `fileSize == 0`, cancel hook, and permission prompt when `canInstallPackages` returns `false` without re-downloading.
  - Test `'更多页面展示应用更新面板并可切换自动检查与体验通道'`: pumps `Home` with injected `AppUpdater`, navigates to「更多」, toggles auto-check and switches channel to `beta` after confirmation dialog.

- [ ] **Step 2: Run failing widget tests**
  - Run: `C:\opt\flutter\bin\flutter.bat test test/update_ui_test.dart`
  - Expected: FAIL.

- [ ] **Step 3: Implement `lib/update_ui.dart` and wire into `lib/main.dart` & `lib/tools_page.dart`**
  - Add `import 'updater.dart';` and `part 'update_ui.dart';` in `lib/main.dart`, add optional test-seam params on `App` / `Home` (defaulting to production `AppUpdater` + `jiapu/device` channel), and trigger `startupUpdateCheck()` post-frame in `_HomeState.initState`.
  - Implement `lib/update_ui.dart` covering startup check, manual check, update dialog (with「先导出备份」calling `menu('导出备份')`), download progress dialog (streaming percentage or indeterminate MB counter + cancel), unknown-sources permission handoff (keeping verified APK on disk so tapping「继续安装」immediately calls `installApk` without re-downloading), and channel switcher.
  - Add `if (showUpdatePanel) updatePanel()` inside `toolsPage` in `lib/tools_page.dart`.

- [ ] **Step 4: Run full test suites across both repositories**
  - Run in `c:\Users\yunzai\gitSpace\jiapu-app`: `C:\opt\flutter\bin\flutter.bat test`
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\backend`: `cargo test`
  - Run in `c:\Users\yunzai\gitSpace\jygyt_web\frontend\admin`: `npm run typecheck; npm run build`
  - Expected: 100% PASS across all tests and builds.
