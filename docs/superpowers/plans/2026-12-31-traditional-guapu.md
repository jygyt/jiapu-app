# Traditional Hanging Genealogy Chart (传统垂丝挂谱) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enable `jiapu-app` to export traditional Chinese vertical-name hanging genealogy charts (传统垂丝挂谱) as high-resolution PNG and custom single-page PDF files with embedded SHA-256-verified single-book payloads, re-import them losslessly across both a dedicated import entry and existing backup/merge flows, and deliver verified ready-to-import files for the user's 「劉氏族譜」 reference chart.

**Architecture:** Split into two clean domain modules—`lib/guapu_codec.dart` (pure Dart payload sanitization, PNG `iTXt` chunk codec with IEEE CRC-32, PDF XMP `/Metadata` XML codec with SHA-256, and bounded zlib decompression) and `lib/guapu.dart` (patrilineal/primary-lineage hanging-tree layout engine + Flutter Canvas PNG/PDF renderer)—wired into existing `workbench.dart`, `tools_page.dart`, `tools20.dart`, and `recovery.dart` without adding any third-party packages.

**Tech Stack:** Flutter 3.x / Dart 3.5+, `pdf: ^3.14.0` (native `PdfMetadata` XMP stream), `archive: ^4.7.1` (`ZLibEncoder`/`ZLibDecoder`/`getCrc32`), `xml: ^7.2.0`, `crypto: ^3.0.8`, `file_picker: 8.3.7`, `flutter_test` + `sqflite_common_ffi`.

**Spec:** `docs/superpowers/specs/2026-12-31-traditional-guapu-design.md`

## Global Constraints

- Zero new packages in `pubspec.yaml`; use only existing dependencies (`pdf`, `archive`, `xml`, `crypto`, `file_picker`, Flutter SDK).
- Flutter SDK path on this Windows host is `C:\opt\flutter\bin\flutter.bat` (add `C:\opt\flutter\bin` to `PATH` when invoking `flutter test` / `flutter analyze`).
- Privacy hard rule: when `hide == true` (隐藏在世及状态未知者资料), exported PNG and PDF MUST contain zero embedded `jiapu-guapu` payload.
- Hard round-trip invariant: `maxGuapuPayloadBytes = 48 * 1024 * 1024` (uncompressed backup JSON) and `maxGuapuFileBytes = 64 * 1024 * 1024` (final file & inflated ceiling); encoder MUST NEVER produce a file that `GuapuCodec.decode` rejects, and MUST NOT silently drop photos.
- Lazy media resolution: embedded backups created from an active `LocalStore` MUST go through `store.exportBackup(...)` so zero dangling `media:<sha256>` refs exist in exported files.
- Canvas bounds: PNG rasterization caps longest side at `12000 px` and total pixels at `16,000,000`, throwing `FormatException('全图过大，请先选择房支导出')` if `scale < 0.75`; PDF custom single page clamps longest side to `[595, 14000]` pt.
- ASCII-safe output filenames: `jiapu-guapu-<timestamp>.pdf` and `jiapu-guapu-<timestamp>.png`.
- Preserve all unrelated existing local git changes (`README.md`, `docs/deployment.md`, `docs/github-release.md`); do not revert or alter them.

## Review Focus

1. **Ordinary JPG/PNG or WeChat-recompressed PNG / non-guapu PDF**: `GuapuCodec.decode` must fail cleanly with a clear Chinese `FormatException` (no range error, XML crash, or raw zlib trace) guiding users to send PDF or send PNG as file.
2. **Both spouses have parents in the same book & share children (`parents(child) == 2`)**: `GuapuLayout` must keep each spouse under their own parent and attach every shared child to **exactly one** parent so zero people are duplicated or dropped.
3. **Corrupted/tampered or zip-bomb payloads (bad PNG CRC-32, truncated chunk, altered PDF XMP SHA-256, inflated payload > 64 MB)**: `GuapuCodec.decode` must reject deterministically without OOM or unhandled exceptions.
4. **Dangling cross-member `Person.info` keys (`婚姻 · <id>`, `marriage:<id>`, `收养/继亲/过继 [子女] · <id>`) after trash removal or single-branch export**: `prepareGuapuPayloadBook` must strip all out-of-scope references so `Book.careLinks()` reports zero issues on re-import and leaks no excluded names.
5. **Degenerate / extreme trees (1-person book, multi-root forest, empty `origins`/`words`, 4+ char names, >36 char notes, skipped generation levels)**: `GuapuLayout` and `GuapuRenderer` must render cleanly without header/root overlap, crossbar-over-text collisions, or math/index errors.

---

### Task 1: Payload Sanitization & PNG/PDF Codec (`lib/guapu_codec.dart`)

**Files:**
- Create: `lib/guapu_codec.dart`
- Test: `test/guapu_codec_test.dart`

**Interfaces:**
- Consumes: `Book`, `Person`, `Library`, `careTypes` from `lib/book.dart`; `cloneBook` from `lib/records.dart`.
- Produces:
  - `const int maxGuapuPayloadBytes = 48 * 1024 * 1024;`
  - `const int maxGuapuFileBytes = 64 * 1024 * 1024;`
  - `const String guapuMissingPayloadMessage = '未在文件中找到可导入的挂谱数据。该文件可能是普通图片、隐私版挂谱，或经微信普通图片压缩丢失了内嵌数据（建议使用挂谱 PDF 或按文件发送）。';`
  - `class GuapuPayloadTooLargeException extends FormatException`
  - `Book prepareGuapuPayloadBook(Book data, {String? branchScope, bool stripPhotos = false})`
  - `class GuapuDecoded { final Library library; final Map<String, dynamic> options; final String sourceFormat; }`
  - `class GuapuCodec`:
    - `static bool isPng(Uint8List bytes)`
    - `static bool isPdf(Uint8List bytes)`
    - `static bool isGuapuCandidate(Uint8List bytes)`
    - `static Uint8List encodeEnvelope(String backupJson, {Map<String, dynamic> options = const {}, DateTime? exportedAt})`
    - `static Uint8List embedInPng(Uint8List pngBytes, Uint8List envelopeUtf8)`
    - `static XmlDocument buildXmpMetadata(Uint8List envelopeUtf8)`
    - `static GuapuDecoded decode(Uint8List bytes)`

- [ ] **Step 1: Write failing unit tests in `test/guapu_codec_test.dart`**

Write tests covering:
1. `prepareGuapuPayloadBook` clears `trash`, `archived`, `pending:*`, dangling `婚姻 · <id>` / `marriage:<id>` / `收养 · <id>` / `收养 子女 · <id>`, and out-of-scope `行传:<id>` / `archive:个人相册:<id>` / `archive:人生经历:<id>`; `Book.careLinks(report: ...)` produces zero reports on the sanitized book.
2. `prepareGuapuPayloadBook(..., branchScope: '长房')` strips `branch:二房`, `archive:家族相册`, `archive:墓葬档案`, `archive:资料待考箱` while keeping `branch:长房`, `origins`, `words`, and `archive:族谱序言`.
3. `prepareGuapuPayloadBook(..., stripPhotos: true)` removes `avatar` and archive `image` entries while preserving all text fields, notes, and links.
4. PNG `iTXt` round-trip: given a minimal valid 1×1 PNG, `GuapuCodec.embedInPng` inserts `iTXt` before `IEND`, preserves PNG signature + `IEND`, and `GuapuCodec.decode` returns identical `Book` (`title`, `people`, `links`, `meta`, `options`, `sourceFormat == 'png'`).
5. PNG tamper & missing-payload cases: flipping a byte in the `iTXt` payload fails CRC-32 with `FormatException`; passing a plain PNG without `jiapu-guapu` chunk or non-PNG/PDF bytes throws `FormatException` with `guapuMissingPayloadMessage`.
6. PDF XMP round-trip: attaching `GuapuCodec.buildXmpMetadata(env)` to a real `pw.Document(metadata: ...)` and calling `await doc.save()` yields `%PDF-` bytes that `GuapuCodec.decode` decodes to the exact `Book` (`sourceFormat == 'pdf'`).
7. PDF tamper & missing-payload cases: altering the `sha256` attribute or payload character fails with `FormatException`; a plain PDF without `<jiapu:guapu>` throws `guapuMissingPayloadMessage`.
8. Ceiling & zip-bomb guards: `encodeEnvelope` with > `maxGuapuPayloadBytes` throws `GuapuPayloadTooLargeException`; a synthetic PNG/PDF whose zlib payload decompresses beyond `maxGuapuFileBytes` (simulated via a small test helper or highly compressible zeros > 64 MB) throws `FormatException` cleanly.

- [ ] **Step 2: Run test to verify it fails**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_codec_test.dart`
Expected: FAIL because `lib/guapu_codec.dart` does not exist yet.

- [ ] **Step 3: Implement `lib/guapu_codec.dart`**

Implement:
- `prepareGuapuPayloadBook`: clone via `cloneBook(data)`, clear `trash` & `archived`, filter `meta` & `Person.info` keys against `activeIds`, apply `branchScope` filtering (`branch:*` + `archive:家族相册`/`墓葬档案`/`资料待考箱`), and apply `stripPhotos` (remove `avatar` and `image` keys inside `archive:*` JSON lists).
- `encodeEnvelope`: validate `utf8.encode(backupJson).length <= maxGuapuPayloadBytes` (else throw `GuapuPayloadTooLargeException`), build JSON `{format: 'jiapu-guapu', schemaVersion: 1, exportedAt, options, backup}`, return UTF-8 bytes.
- PNG `iTXt`: validate 8-byte PNG signature, walk chunks with strict offset bounds (`length <= remaining - 12`), build `iTXt` data `[ascii('jiapu-guapu'), 0, 1, 0, 0, 0, ...zlibBytes]`, compute big-endian `getCrc32([...ascii('iTXt'), ...data])`, insert before `IEND`, verify total bytes `<= maxGuapuFileBytes` (else throw `GuapuPayloadTooLargeException`). On decode: walk chunks, verify `iTXt` keyword `jiapu-guapu` and CRC-32, bounded-inflate (using `dart:io` `ZLibDecoder` / chunked `ByteConversionSink` counting decoded bytes and throwing immediately once `> maxGuapuFileBytes`), verify envelope & `Library.parse(backup)`.
- PDF XMP: `buildXmpMetadata` builds `<x:xmpmeta><rdf:RDF><rdf:Description xmlns:jiapu="https://jiapu.local/ns/guapu/1.0/"><jiapu:guapu format="jiapu-guapu" version="1" encoding="zlib+base64" sha256="...">...</jiapu:guapu></rdf:Description></rdf:RDF></x:xmpmeta>`. On decode: verify `%PDF-` header and `<= maxGuapuFileBytes`, locate `<jiapu:guapu` .. `</jiapu:guapu>` in raw bytes (byte-sequence search without decoding entire binary PDF as UTF-8!), parse snippet with `XmlDocument.parse`, validate attributes, base64-decode, bounded-inflate, verify `sha256` against inflated UTF-8, parse envelope & `Library.parse(backup)`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_codec_test.dart`
Expected: PASS (all codec tests green).

---

### Task 2: Traditional Hanging-Chart Layout Engine (`lib/guapu.dart` — Layout Layer)

**Files:**
- Create: `lib/guapu.dart`
- Test: `test/guapu_layout_test.dart`

**Interfaces:**
- Consumes: `Book`, `Person` from `lib/book.dart`; `records` from `lib/records.dart`.
- Produces:
  - `class GuapuOptions { final bool hide; final bool showSpouses; final bool showNotes; final int noteMaxChars; const GuapuOptions({this.hide = false, this.showSpouses = false, this.showNotes = true, this.noteMaxChars = 36}); }`
  - `class GuapuNode { final Person person; final String displayName; final String displayNote; final List<String> spouseLabels; final int row; final int generation; final List<GuapuNode> children; double x, top, nameHeight, noteHeight, slotWidth, subtreeWidth; double get bottom; double get nameBottom; }`
  - `class GuapuRow { final int rowIndex; final int level; final int generation; final String label; final double top; final double bottom; final double labelCenterY; final bool showRightLabel; }`
  - `class GuapuHeader { final String title; final String origins; final String poemHeading; final List<String> poemLines; final Rect titleRect; final Rect? originsRect; final Rect? poemRect; final double headerBottom; }`
  - `String formatVerticalNote(String raw, {int maxChars = 36})`
  - `List<String> formatGenerationPoem(String raw)`
  - `class GuapuLayout { final Book book; final GuapuOptions options; final GuapuHeader header; final List<GuapuNode> roots; final List<GuapuNode> allNodes; final List<GuapuRow> rows; final Size size; final double rightLabelX; GuapuLayout(this.book, {this.options = const GuapuOptions()}); }`

- [ ] **Step 1: Write failing unit tests in `test/guapu_layout_test.dart`**

Write tests covering:
1. Header derivation: uses `meta['origins']` when present; falls back to first `archive:族谱序言` record's `text` when `origins` empty; formats unformatted 20-char `words` (`嗣祥成庆永镇泽林焕培宽厚传家远惟德昭世昌`) into `['嗣祥成庆永  镇泽林焕培', '宽厚传家远  惟德昭世昌']` and infers `刘氏字辈：` from predominant surname; preserves explicit line breaks when user already formatted `words`.
2. Vertical note formatting: `formatVerticalNote('北京定居 后代不详')` → `'︵北京定居 后代不详︶'`; strips redundant outer `（...）` before wrapping; converts inner `（` / `）` to `︵` / `︶`; truncates notes longer than 36 chars with `…` inside `︵...︶`.
3. Spouse deduplication & double-parented couples:
   - Founding couple `(A, B, 0)` with child `C` linked to both `A` and `B`: `roots.length == 1`, `C` appears once under primary root, `showSpouses: false` has empty `spouseLabels`, `showSpouses: true` puts `配<B.name>` on root and widens `slotWidth`.
   - Married-in spouse `S` (no parents) linked to parented son `A`: `S` is attached to `A` and does NOT become a separate root.
   - Both spouses `A` and `B` have their own parents in the book and share child `C`: both `A` and `B` appear under their respective parents; `C` appears **once** in `allNodes`.
4. Row alignment, sibling ordering & right-edge labels:
   - Siblings honor `info['order']` ascending then insertion order.
   - Right-side generation label resolves `wordFor(level)` → modal `info['word']` → `第N世`, wrapped in `(...)`.
   - Disconnected sub-root at deeper `level` aligns on its exact generation row.
5. Vertical geometry & collision invariants:
   - 2-char name (`刘磊`) has identical `nameHeight` to 3-char name (`刘林强`); 4-char name (`欧阳修远`) has strictly greater `nameHeight`.
   - Leaf node with long note (`刘丙旭`) extends downward without inflating `row.bottom` for sibling nodes; non-leaf node with note expands `row.bottom` so children's crossbar stays strictly below `node.bottom`.
   - Single-root wide tree nests root cleanly between left `originsRect` and right `poemRect` with zero horizontal overlap (`originsRect.right < rootLeft` and `rootRight < poemRect.left`), and its crossbar sits below `header.headerBottom`.
   - Multi-root tree or narrow single-root tree places row 0 strictly below `header.headerBottom` (`rows.first.top >= header.headerBottom`).
   - Degenerate 1-person book with empty `origins` and empty `words` builds cleanly with positive `size` and `allNodes.length == 1`.
   - Privacy mode (`hide: true`) masks living/unknown-state member names to `'隐私成员'`, hides `displayNote` and `spouseLabels`, while preserving deceased (`state == '已故'`) names.

- [ ] **Step 2: Run test to verify it fails**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_layout_test.dart`
Expected: FAIL because `lib/guapu.dart` does not exist yet.

- [ ] **Step 3: Implement `GuapuOptions`, helpers, and `GuapuLayout` in `lib/guapu.dart`**

Implement cleanly with deterministic metrics (using exact character metrics constants matching the renderer so layout tests run fast and consistently without font flakiness):
- Primary lineage selection algorithm per Spec 5.2 (union spouse + co-parent groups; prefer members with parents, then predominant surname, then `gender == '男'`, then sibling order; unique single-parent child attachment).
- Subtree width calculation (`slotWidth = baseColWidth + spouseCount * spouseColWidth`, `subtreeWidth = max(slotWidth, sum(children))`), midpoint-of-children X centering.
- Header layout (title centered, left origins wrapped conservatively by char width estimate + `TextPainter` height estimate, right poem formatted cleanly), checking horizontal clearance (`>= 36 px` both sides) for single-root nesting vs below-header placement.
- Right-edge generation column placed cleanly beyond tree right edge; suppress right-edge label only on rows whose Y overlaps `poemRect` (matching reference `劉氏族譜` where `(庆)` starts cleanly below the poem!).

- [ ] **Step 4: Run tests to verify they pass**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_layout_test.dart`
Expected: PASS (all layout tests green).

---

### Task 3: Traditional Hanging-Chart Canvas PNG & PDF Renderer (`lib/guapu.dart` — Renderer Layer)

**Files:**
- Modify: `lib/guapu.dart`
- Test: `test/guapu_render_test.dart`

**Interfaces:**
- Consumes: `GuapuLayout`, `GuapuOptions`, `GuapuCodec`, `prepareGuapuPayloadBook`, `maxGuapuFileBytes`, `LocalStore`.
- Produces (in `lib/guapu.dart`):
  - `class GuapuRenderer`:
    - `final Book book; final GuapuOptions options; final GuapuLayout layout;`
    - `GuapuRenderer(this.book, {this.options = const GuapuOptions()})`
    - `void paint(Canvas canvas)`
    - `Future<Uint8List> renderPng({String? backupJson})`
    - `Future<Uint8List> renderPdf({String? backupJson})`

- [ ] **Step 1: Write failing tests in `test/guapu_render_test.dart`**

Write tests covering:
1. Full PNG export (`hide: false`, with `backupJson`) produces valid decodable PNG (`ui.decodeImageFromList` succeeds with positive dimensions) AND `GuapuCodec.decode(pngBytes)` restores the exact `Book` (title, meta, people, links, notes, options).
2. Full PDF export (`hide: false`, with `backupJson`) starts with `%PDF-` AND `GuapuCodec.decode(pdfBytes)` restores the exact `Book`.
3. Privacy PNG & PDF exports (`hide: true`, EVEN IF `backupJson` is mistakenly passed) produce valid PNG / PDF bytes, and `GuapuCodec.decode` throws `FormatException` (`guapuMissingPayloadMessage`) proving ZERO payload was embedded.
4. Empty book throws `FormatException('请先添加成员')`.
5. `LocalStore` lazy-media round-trip: save a book with an inline avatar (`media:<sha256>` externalized on disk), prepare sanitized book + `store.exportBackup(...)`, render PDF, decode via `GuapuCodec.decode`, and verify decoded avatar equals the original Base64 (no `media:` refs left!).

- [ ] **Step 2: Run test to verify it fails**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_render_test.dart`
Expected: FAIL because `GuapuRenderer` is not defined yet.

- [ ] **Step 3: Implement `GuapuRenderer` in `lib/guapu.dart`**

Implement:
- Palette: parchment cream `Color(0xFFFAF7EE)`, primary ink `Color(0xFF1A1815)`, secondary ink `Color(0xFF2B2622)`, muted spouse ink `Color(0xFF5A5248)`.
- Typography: classic Chinese serif fallback stack `fontFamilyFallback: const ['STSong', 'Songti SC', 'Noto Serif CJK SC', 'KaiTi', 'SimSun', 'serif']`.
- `paint(Canvas canvas)`:
  1. Fill cream background.
  2. Paint centered bold title with generous letter spacing.
  3. Paint top-left origins paragraph (with first-line 2-char full-width indent `　　`) if non-empty.
  4. Paint top-right generation poem (`<poemHeading>` + aligned lines) if non-empty.
  5. Paint crisp orthogonal parent-child connector lines:
     - 1 child with same X → straight vertical segment from parent bottom + gap to child top - gap.
     - 2+ children (or offset single child) → vertical drop from parent bottom to crossbar Y, horizontal bar from first child X to last child X, vertical ticks down to each child top.
  6. Paint each `GuapuNode`:
     - Vertical name characters stacked top-to-bottom; for 2-char names, place char 0 at top slot and char 1 at bottom slot (3rd-char position) so height matches 3-char names!
     - If `displayNote.isNotEmpty`, paint vertical note characters directly beneath the name in smaller size.
     - If `spouseLabels.isNotEmpty`, paint each spouse label vertically to the left of the main column in muted smaller ink.
  7. Paint right-edge generation labels `(庆)` `(永)` ... vertically centered on each row where `row.showRightLabel == true`.
- `renderPng({String? backupJson})`:
  - Compute `scale = min(2.5, min(12000 / size.longestSide, sqrt(16000000 / (size.width * size.height))))`; throw `FormatException('全图过大，请先选择房支导出')` if `scale < 0.75`.
  - Rasterize via `ui.PictureRecorder` + `pic.toImage(...)` + `toByteData(format: ui.ImageByteFormat.png)`.
  - If `!options.hide && backupJson != null`, embed via `GuapuCodec.embedInPng(rawPng, GuapuCodec.encodeEnvelope(backupJson, options: ...))`.
- `renderPdf({String? backupJson})`:
  - Rasterize raw PNG (without duplicate PNG `iTXt` chunk since PDF carries XMP metadata cleanly).
  - Compute custom `PdfPageFormat(pageW, pageH)` preserving aspect ratio with longest side clamped to `[595, 14000]` pt (`scalePt = 0.72` clamped).
  - Build `pw.Document(title: book.title, creator: '家谱', metadata: (!options.hide && backupJson != null) ? GuapuCodec.buildXmpMetadata(GuapuCodec.encodeEnvelope(...)) : null)` with single zero-margin page containing `pw.Image(pw.MemoryImage(rawPng), fit: pw.BoxFit.contain)`.
  - Validate `pdfBytes.length <= maxGuapuFileBytes` (else throw `GuapuPayloadTooLargeException`).

- [ ] **Step 4: Run tests to verify they pass**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_render_test.dart`
Expected: PASS (all render & round-trip tests green).

---

### Task 4: UI Integration — Export Center, Dedicated Import, and Collaborative Backup/Merge (`workbench.dart`, `tools_page.dart`, `tools20.dart`, `recovery.dart`)

**Files:**
- Modify: `lib/recovery.dart` (extract `Library? decodeBackupBytesSync` / `Future<Library?> decodeBackupBytes(BuildContext, Uint8List)` supporting PNG/PDF guapu + `JP02` + JSON)
- Modify: `lib/workbench.dart` (`publish()` adds `传统挂谱 PDF` and `传统挂谱 PNG` flows, spouse display toggle, privacy/editable options, large-photo fallback dialog, WeChat sharing note)
- Modify: `lib/tools_page.dart` (add `传统挂谱导入` under `备份与协作`)
- Modify: `lib/tools20.dart` (add `guapuImport()` method)
- Test: `test/guapu_ui_test.dart`

**Interfaces:**
- Consumes: `GuapuCodec`, `GuapuRenderer`, `GuapuOptions`, `GuapuPayloadTooLargeException`, `prepareGuapuPayloadBook`.
- Produces:
  - In `lib/recovery.dart`: `Future<Library?> decodeBackupBytes(BuildContext context, Uint8List data)` (called by `pickBackup(context)` so `导入备份`, `检查备份文件`, `合并与增量导入`, and `Recovery` all support guapu PNG/PDF automatically).
  - In `lib/tools20.dart`: `Future<void> guapuImport()`.
  - In `lib/workbench.dart`: `publish()` options list starts with `'传统挂谱 PDF'`, `'传统挂谱 PNG'`, followed by all existing formats unchanged.

- [ ] **Step 1: Write failing widget & integration tests in `test/guapu_ui_test.dart`**

Write tests covering:
1. Opening 「更多」 tab shows `传统挂谱导入` under `备份与协作`; tapping 「导出中心」 dialog lists `传统挂谱 PDF` and `传统挂谱 PNG` alongside `族谱长图 PNG`, `世系册 PDF`, `传统竖排 PDF`, `成员表 Excel`, `本谱备份 JSON`.
2. `decodeBackupBytes` seamlessly decodes: (a) standard JSON backup, (b) guapu PNG bytes, (c) guapu PDF bytes, and throws clear `FormatException` for a privacy-mode guapu PNG.
3. End-to-end family collaboration test: export `Book` A as guapu PDF → decode on relative's device → add child `新成员` → export updated guapu PDF → decode on original device → `MergePlan(original, returned).build({}, skipped)` preserves original IDs and cleanly adds `新成员` with parent link intact.

- [ ] **Step 2: Run test to verify it fails**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_ui_test.dart`
Expected: FAIL because UI entries and `decodeBackupBytes` do not exist yet.

- [ ] **Step 3: Implement changes in `lib/recovery.dart`, `lib/workbench.dart`, `lib/tools_page.dart`, and `lib/tools20.dart`**

1. `lib/recovery.dart`:
   - Add `Future<Library?> decodeBackupBytes(BuildContext context, Uint8List data)`: if `GuapuCodec.isGuapuCandidate(data)` → return `GuapuCodec.decode(data).library`; else existing `JP02` password unlock / UTF-8 JSON `Library.parse`.
   - Update `pickBackup(context)` to delegate to `decodeBackupBytes(context, data)`.
2. `lib/workbench.dart`:
   - In `publish()`, prepend `'传统挂谱 PDF'` and `'传统挂谱 PNG'` to the options dialog.
   - When a guapu mode is chosen:
     - Check `b.people.isEmpty`.
     - Offer branch scope (`全部成员` / `仅 <房支>`) when `b.branches.isNotEmpty`, recording `String? branchScope`.
     - Offer spouse option: `['不显示配偶（经典垂丝图）', '旁注配偶（小字竖排）']`.
     - Offer privacy/editable option: `['包含个人资料（内嵌数据，亲友可导回编辑）', '隐藏在世及状态未知者资料（仅查看打印，不内嵌数据）']`.
     - Show clear confirmation message noting member count, embedded editability / privacy status, and for editable PNG noting WeChat「文件」或「原图」sharing advice.
     - Inside `working('正在生成挂谱', ...)`: build `GuapuRenderer(data, options: GuapuOptions(hide: hide, showSpouses: showSpouses))`; when `!hide`, generate sanitized `payloadBook = prepareGuapuPayloadBook(data, branchScope: branchScope)` and export backup JSON via `store.exportBackup` (or `.backup()`); catch `GuapuPayloadTooLargeException` outside `working` (so dialog isn't covered by spinner!), prompt user with `confirm('当前族谱照片较多，内嵌完整相册超出挂谱 64 MB 安全上限。是否改用「轻量可编辑模式」（保留全部文字、生卒与亲属关系，不含照片与头像）导出？选取消可改用「导出备份 / 加密备份」迁移完整相册。')`, and retry with `stripPhotos: true` if confirmed!
     - Save as `jiapu-guapu-<timestamp>.pdf` or `.png`.
3. `lib/tools_page.dart` & `lib/tools20.dart`:
   - Add `ListTile(leading: const Icon(Icons.account_tree), title: const Text('传统挂谱导入'), subtitle: const Text('从本应用导出的挂谱 PNG / PDF 还原族谱'), onTap: () => task(guapuImport))` in `备份与协作`.
   - Implement `guapuImport()` in `lib/tools20.dart`: pick `['png', 'pdf']` with `withData: true`, decode via `GuapuCodec.decode(bytes)`, check `books.length == 1`, show confirmation preview (`新增独立族谱「${b.title}」，含 ${b.people.length} 人、${b.links.length} 条关系。\n${b.people.take(10).map((p) => p.name).join("、")}`), call `await appendBook(b)`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test test/guapu_ui_test.dart`
Expected: PASS (all UI & collaboration tests green).

---

### Task 5: 「劉氏族譜」 Sample Generation, Visual Verification & Docs

**Files:**
- Create: `tool/generate_liushi_guapu_test.dart`
- Create (generated): `samples/liushi-zupu.json`, `samples/liushi-zupu-guapu.png`, `samples/liushi-zupu-guapu.pdf`
- Modify: `README.md` (add concise Traditional Guapu import/export mention without touching existing modified sections)
- Modify: `功能与使用说明.md` (add Traditional Guapu usage guide)

**Interfaces:**
- Consumes: `Book`, `Library`, `GuapuRenderer`, `GuapuOptions`, `GuapuCodec`, `issues` from `lib/records.dart`.
- Produces: Verified importable artifacts `samples/liushi-zupu.json`, `samples/liushi-zupu-guapu.png`, `samples/liushi-zupu-guapu.pdf`.

- [ ] **Step 1: Write `tool/generate_liushi_guapu_test.dart` encoding the complete 104-person 「劉氏族譜」 from Spec Appendix A**

Include:
- Real Windows serif/calligraphy font loading (`STKAITI.TTF` / `STSONG.TTF` / `simkai.ttf` / `Deng.ttf`, matching `tool/generate_screenshots_test.dart`).
- Exact 104 members, 103 links, sibling `order`, `word` auto-populated from `book.wordFor(level)`, `title = '劉氏族譜'`, `meta['origins']`, `meta['words']`, `meta['start'] = '1'`, `meta['offset'] = '3'`, and `刘丙旭`'s `note = '北京定居 后代不详'`.
- Write `samples/liushi-zupu.json`, `samples/liushi-zupu-guapu.png`, `samples/liushi-zupu-guapu.pdf`.
- Assertions:
  - `book.people.length == 104`, `book.links.length == 103`.
  - `GuapuCodec.decode(pngBytes)` and `GuapuCodec.decode(pdfBytes)` both return 104 people, 103 links, exact `origins`, `words`, `offset == 3`, `刘丙旭.note == '北京定居 后代不详'`.
  - `Library.parse(jsonString)` matches identically.
  - `issues(decoded)` has zero generation-word mismatches, zero duplicate names, and zero broken links (only expected `出生日期待补充` since reference chart has no dates).

- [ ] **Step 2: Run generator & visually inspect `samples/liushi-zupu-guapu.png`**

Run: `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test tool/generate_liushi_guapu_test.dart`
Then open `samples/liushi-zupu-guapu.png` with `read_file` (high resolution) and visually compare it side-by-side against the user's reference `劉氏族譜` JPG. Tune spacing/margins/typography in `lib/guapu.dart` if anything overlaps, clips, or looks unbalanced, then re-run until clean!

- [ ] **Step 3: Update documentation (`README.md` & `功能与使用说明.md`) and run full verification suite**

Add concise documentation on exporting/importing traditional hanging charts (PDF vs PNG WeChat sharing tips, privacy behavior, spouse side-note toggle, collaborative merge).
Run full verification:
- `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter analyze --no-fatal-infos`
- `$env:Path = "C:\opt\flutter\bin;$env:Path"; flutter test`
Expected: `No issues found!` and 100% of existing + new tests PASS.
