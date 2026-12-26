# 家谱（jiapu-app）系统架构文档

本文档从分层架构、模块职责、SQLite v3 持久化与照片懒加载模型、加密与灾备设计、核心领域算法以及 Android 原生桥接几个层面，完整阐述 `jiapu-app` 的技术实现。

---

## 1. 总体分层架构

```mermaid
flowchart TD
    UI["表现层 (Flutter UI)\nmain / overview / tree / profile / relations\nworkbench / tools_page / reader / guide / update_ui"]
    DOMAIN["领域引擎层\nbook / layout / kin / dates / calendar\nrecords / insights / importer / ged / publish"]
    STORAGE["持久化与媒体层\nstorage (SQLite v3) / vault (AES-256-GCM + MediaFiles)\nmedia_ui (MediaScope + FileImage) / recovery"]
    OPS["运维与安全支撑层\ndiagnostics (全局捕获 + 脱敏轮转日志)\nupdater (ETag + Range + SHA-256)"]
    NATIVE["Android 原生桥接层 (Kotlin)\nMainActivity (jiapu/device, jiapu/ocr)\nBiometricPrompt / FileProvider / Memorial / ML Kit"]

    UI --> DOMAIN
    UI --> STORAGE
    UI --> OPS
    DOMAIN --> STORAGE
    OPS --> STORAGE
    OPS --> NATIVE
    UI --> NATIVE
```

---

## 2. 代码模块职责清单

### 2.1 Dart 核心代码（`lib/` 共 29 个文件）

| 分类 | 文件 | 核心职责 |
| --- | --- | --- |
| **应用入口与导航** | [main.dart](../lib/main.dart) | `runZonedGuarded` 启动入口、`App`/`Home` 状态机、底部 5 Tab、事务提交 `commit`、撤销/重做与导入导出菜单 |
| | [overview.dart](../lib/overview.dart) | 首页堂号横幅、人数/世代/在世概览、本人卡片、修谱工作台汇总 |
| | [tools_page.dart](../lib/tools_page.dart) | 「传承」与「更多」页布局面板与功能入口路由 |
| | [desk.dart](../lib/desk.dart) | 纪念日本地提醒计算与开关、待补资料分类工作台 |
| | [workbench.dart](../lib/workbench.dart) | 统一任务错误封装 `task`、导出中心、修谱历史恢复、跨谱合并核对、家族文化与相册展示 |
| | [tools20.dart](../lib/tools20.dart) | 加密备份、Excel 导入、同谱人物去重、待处理关系重试、婚姻/非生亲家庭档案、分支近亲图 |
| | [entry_tools.dart](../lib/entry_tools.dart) | 通用动态表单、房支管理、家庭与名单批量录入、族谱体检列表 |
| | [reader.dart](../lib/reader.dart) | 只读浏览模式、近期纪念日/家族时间轴页面、GEDCOM 交换页 |
| | [guide.dart](../lib/guide.dart) | 照片存储检查、修谱宗族资料、人物行传编辑、家族统计、内嵌图文「使用帮助」 |
| **核心交互页面** | [tree.dart](../lib/tree.dart) | 交互式世系谱图画布（缩放、平移、全图、小地图、折叠后代、直系高亮、非生亲虚线） |
| | [profile.dart](../lib/profile.dart) | 人物资料编辑器、草稿防抖落盘、阳历日历选择器与 `solarToLunar` 农历自动回填、`lunarHint` 反查 |
| | [relations.dart](../lib/relations.dart) | 亲属关系查询页（双人选择、互换、直系祖先/后代、称谓与路径展示） |
| **领域模型与算法** | [book.dart](../lib/book.dart) | `Person`、`Book`、`Library` 核心数据结构、关系约束校验、回收站恢复、`media:` 引用与备份校验和 |
| | [layout.dart](../lib/layout.dart) | `Pedigree` 世系树布局算法（支持万人规模百毫秒内排版） |
| | [kin.dart](../lib/kin.dart) | `Kin` 图遍历、共同祖先、直系/旁系/姻亲/非生亲称谓推算 |
| | [dates.dart](../lib/dates.dart) | `GeneDate` 不完整公历解析（年/年月/年月日）、年龄/享年计算与生卒合法性校验 |
| | [calendar.dart](../lib/calendar.dart) | 未来 30 天纪念日计算（农历优先、闰月精准匹配、历史时间轴聚合） |
| | [records.dart](../lib/records.dart) | 族谱体检 `issues`、批量文本解析 `parseRows`、`cloneBook`、`MergePlan` 冲突检测与合并 |
| | [insights.dart](../lib/insights.dart) | `FamilyStats` 家族多维统计与完整度计算、`narrative` 人物行传初稿生成 |
| | [importer.dart](../lib/importer.dart) | Excel `.xlsx` 解析导入、同谱人物去重合并 `consolidate` |
| | [ged.dart](../lib/ged.dart) | GEDCOM 7 UTF-8 基础资料双向导入导出 |
| | [publish.dart](../lib/publish.dart) | 高清长图 PNG、A4/A3 横排与竖排 PDF 世系册、Excel 成员表生成（含隐私脱敏） |
| **持久化、媒体与灾备** | [storage.dart](../lib/storage.dart) | `LocalStore` SQLite v3 读写、Schema 升级校验、增量写表、历史快照轮转、懒加载与导出还原 |
| | [vault.dart](../lib/vault.dart) | `protect`/`unlock` 加密备份、`MediaFiles` SHA-256 独立图片存储、完整性检查与 7 天孤立清理 |
| | [media_ui.dart](../lib/media_ui.dart) | `MediaScope` `InheritedWidget` 与 `mediaImageProvider`（`FileImage` 懒加载 + 兼容 Base64） |
| | [recovery.dart](../lib/recovery.dart) | `active.txt` 指针管理、密码弹窗、备份读取与数据库损坏独立恢复页 `Recovery` |
| **运维诊断与自动更新** | [diagnostics.dart](../lib/diagnostics.dart) | `DiagnosticLog` 全局异常捕获、敏感凭据脱敏、200 条/256 KB 原子轮转落盘、`DiagnosticLogPage` |
| | [updater.dart](../lib/updater.dart) | `AppUpdater` 核心更新服务（ETag/304、逐跳重定向、Range 断点续传、SHA-256 校验） |
| | [update_ui.dart](../lib/update_ui.dart) | `UpdateBridge`、「更多」页更新面板、普通/强制更新对话框、进度条与权限引导 |

### 2.2 Android 原生代码（`android/app/src/main/`）

| 文件 | 核心职责 |
| --- | --- |
| [MainActivity.kt](../android/app/src/main/kotlin/cn/jiapu/jiapu/MainActivity.kt) | 继承 `FlutterFragmentActivity`，承载 `jiapu/device`（应用锁 `BiometricPrompt` + `FLAG_SECURE`、纪念日调度、外部地图、应用信息、安装权限、`FileProvider` APK 安装）与 `jiapu/ocr`（ML Kit 中文识别） |
| [Memorial.kt](../android/app/src/main/kotlin/cn/jiapu/jiapu/Memorial.kt) | `BroadcastReceiver`，管理未来 30 天本地纪念日 `AlarmManager` 定时与开机 `BOOT_COMPLETED` 重建 |
| [AndroidManifest.xml](../android/app/src/main/AndroidManifest.xml) | 声明 4 项最小权限、禁用 `allowBackup`、注册 `Memorial` 与 `FileProvider` |
| [file_paths.xml](../android/app/src/main/res/xml/file_paths.xml) | 将 `FileProvider` 共享目录严格限定在 `<cache-path path="updates/"/>` |
| [proguard-rules.pro](../android/app/proguard-rules.pro) | Release R8 混淆与资源裁剪保留规则 |

---

## 3. 数据模型与 SQLite v3 存储架构

### 3.1 数据库表结构

```mermaid
erDiagram
    genealogy {
        INTEGER id PK
        TEXT title
        TEXT meta
    }
    supplement {
        INTEGER book PK
        INTEGER part PK
        TEXT body
    }
    person {
        INTEGER book PK
        TEXT id PK
        INTEGER position
        TEXT name
        INTEGER level
        TEXT note
        TEXT info
        INTEGER deleted
    }
    avatar {
        INTEGER book PK
        TEXT id PK
        TEXT data
    }
    relation {
        INTEGER book PK
        INTEGER position PK
        TEXT src
        TEXT dst
        INTEGER kind
    }
    revision {
        INTEGER stamp PK
        INTEGER part PK
        TEXT body
    }
    draft {
        TEXT id PK
        TEXT body
    }
    operation {
        INTEGER id PK
        INTEGER stamp
        TEXT summary
    }
    app_pref {
        TEXT key PK
        TEXT value
    }

    genealogy ||--o{ person : "book"
    genealogy ||--o{ relation : "book"
    genealogy ||--o{ supplement : "chunked meta"
    person ||--o| avatar : "avatar ref"
```

### 3.2 关键持久化设计
- **UTF-16 安全分段（`chunkEnd`）**：当 `genealogy.meta` 或 `revision` 快照超过 131,072 字符时自动拆行写入 `supplement` / `revision`，并在切分边界检测高代理项（`0xd800..0xdbff`），保证生僻字（如 `𠮷`）绝不被截断损坏。
- **增量差量写入与事务一致性**：`LocalStore.save()` 全程在单个 SQLite 事务内执行，对比 `previous` 仅更新发生变化的 `genealogy` / `person` / `avatar` / `relation` 行；写失败时 `Home.commit()` 自动按 `before` 快照回滚内存状态。
- **防丢快照策略**：每次有效变更前自动保存整库 JSON（内含 `media:<sha256>` 引用而非大图本体）到 `revision` 表，按「最近 8 次修改 + 最近 7 个修改日各自最后一次」自动清理过期快照；同时在 `operation` 表保留最近 100 条人类可读操作摘要。
- **Schema 升级校验**：v1（单表 `library`）升级至 v3 时，迁移写入后会整库重读并与旧数据执行 `DeepCollectionEquality` 深度比对，不一致则直接抛错中止并回滚事务，确保原库数据完好。

---

## 4. 照片懒加载与内容寻址媒体仓

为解决传统家谱 App 照片增多后启动慢、内存占用高、每次保存全量重算的问题，系统实现了基于内容寻址的懒加载架构：

```mermaid
flowchart LR
    PICK["用户选图 / 外部导入\n(Base64)"] --> SAVE["LocalStore.save()"]
    SAVE --> EXT["MediaFiles.externalizeValue()\nSHA-256 哈希 -> 临时文件写盘 -> rename"]
    EXT --> DISK["<db>.media/<64位sha256>\n去重独立文件"]
    EXT --> MEM["内存与 SQLite 仅存\nmedia:<64位sha256> (70字节)"]
    MEM --> RENDER["MediaScope + FileImage\n按需异步解码 + Flutter ImageCache LRU"]
    MEM --> EXPORT["导出 .json / .jiapu 时\nexportBackup() 按需还原 Base64"]
```

- **启动零图片解码**：`main()` 调用 `store.load(lazyMedia: true)`，SQLite 读出即保持 `media:<sha256>` 字符串引用，不触发任何磁盘图片读取与 Base64 膨胀。
- **O(1) 增量持久化**：`MediaFiles.externalizeValue()` 遇到已有 `media:<sha256>` 直接跳过解码和哈希；保存完成后 `commit()` 同步调用 `externalizeLibrary(lib)` 释放本次新增图片的临时 Base64 内存。
- **安全隔离与跨格式比对**：外部不受信任备份走 `Library.parse(data)`（默认 `allowMediaRefs = false`）严格要求合法 Base64；跨谱合并（`MergePlan`）与去重（`duplicates`）统一通过 `mediaSignature()` 将 Base64 归一化为 `media:<sha256>` 比对，避免同一张照片误报冲突。
- **完整性审计与安全清理**：`MediaFiles.inspect()` 扫描当前库、回收站、撤销点与全部 `revision` 快照中的引用，逐文件复算 SHA-256；仅当缺失和损坏均为 0 时，允许清理超过 7 天未被引用的孤立图片文件。

---

## 5. 加密备份与灾难恢复

- **加密备份封装格式（`.jiapu`）**：
  - 结构：`ASCII "JP02" (4B) + PBKDF2 Salt (12B) + AES-GCM Nonce (12B) + Ciphertext + GCM Tag (16B)`
  - 密钥派生：`PBKDF2-HMAC-SHA256`，600,000 次迭代，输出 256-bit 密钥；全部加解密在 `Isolate.run` 中异步执行不阻塞 UI 线程。
  - 普通明文 `.json` 备份附加顶层 `sha256` 完整性校验字段（`Library.attachChecksum`）。
- **数据库损坏恢复（`Recovery`）**：
  - `activeStore()` 通过 `<dbDir>/active.txt` 决定当前激活的数据库文件名（默认 `jiapu.db`，仅允许白名单正则 `^(jiapu|restore-[a-f0-9]+)\.db$`）。
  - 启动打开或迁移失败时记录诊断日志并进入 `Recovery` 页面：用户从外部备份恢复时，先写入全新的 `restore-<uid>.db` 并复读核验族谱数量，再通过 `active.txt.tmp -> rename` 原子切换，原损坏库文件完整保留以供事后取证。

---

## 6. 核心领域引擎与算法

1. **万人世系布局（`Pedigree`，[lib/layout.dart](../lib/layout.dart)）**：
   - 将配偶对聚合成布局单元，通过递归子树跨度计算为每一代分配无重叠横纵坐标；支持分支折叠隐藏与局部近亲视图重排，单元测试中 10,000 人全谱布局稳定在 40–100 ms。
2. **亲属关系与称谓推算（`Kin`，[lib/kin.dart](../lib/kin.dart)）**：
   - 构建包含亲子、配偶与双向有效非生亲记录的关系图，采用广度优先搜索求最短路径与共同祖先，结合性别、父系/母系分支与长幼排序（`order` / `birth`）推算规范中文称谓；长幼信息不足时严谨输出合称（如“伯父或叔父”）。
3. **日期与公农历双轨（[dates.dart](../lib/dates.dart) / [profile.dart](../lib/profile.dart) / [calendar.dart](../lib/calendar.dart)）**：
   - `GeneDate` 同时支持年、年月、年月日及 `-` / `/` / `.` / `年月日` 多分隔符；1901–2099 年完整公历经 `lunar` 包双向换算，并输出与纪念日正则 `^(\d{4})[-年](闰?)(\d{1,2})[-月](\d{1,2})日?$` 严格对齐的数字农历格式。

---

## 7. 原生通道、诊断与质量门禁

### 7.1 Android MethodChannel 契约

- **`jiapu/device`**：
  - `locked` / `toggle`：`BiometricPrompt` 身份验证与 `FLAG_SECURE` 截屏保护
  - `notifications` / `enable` / `schedule`：Android 13+ 通知权限申请与 `Memorial` 闹钟调度
  - `geo`：向系统地图应用发起坐标 Intent（无需定位权限）
  - `appInfo` / `canInstallPackages` / `openInstallPermission` / `installApk`：应用内更新原生能力（`installApk` 严格校验 `canonicalFile` 位于 `cacheDir/updates/` 内）
- **`jiapu/ocr`**：
  - `recognize(Uint8List)`：离线调用 Google ML Kit 中文文本识别器并在 `onComplete` 及时关闭客户端与回收 `Bitmap`。

### 7.2 异常治理与自动化验证

- **三层全局异常兜底**：`runZonedGuarded` + `FlutterError.onError` + `PlatformDispatcher.instance.onError`，配合关键业务路径显式埋点，所有记录经 `DiagnosticLog.sanitize()` 剔除 Bearer Token、密码参数与长 Base64 串后写入 `<dbDir>/diagnostics.log`。
- **工程门禁**：[analysis_options.yaml](../analysis_options.yaml) 强制拦截 `use_build_context_synchronously`、`cancel_subscriptions`、`close_sinks`、`unused_import` 等高危问题；[.github/workflows/ci.yml](../.github/workflows/ci.yml) 持续运行静态分析、15 个测试文件（82+ 用例，涵盖数据库迁移、加密往返、懒加载、诊断日志、日期选择、更新协议与万人性能）及 Android 构建校验。
