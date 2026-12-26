import 'package:lunar/lunar.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import 'book.dart';
import 'dates.dart';
import 'diagnostics.dart';
import 'media_ui.dart';
import 'tree.dart';

const labels = {
  'branch': '房支',
  'milk': '乳名',
  'courtesy': '字',
  'art': '号',
  'birthText': '出生考证',
  'deathText': '逝世考证',
  'migration': '迁徙经过',
  'burial': '墓碑及坐标',
  'alias': '谱名或曾用名',
  'lunarBirth': '农历出生',
  'lunarDeath': '农历逝世',
  'era': '历史纪年原文',
  'source': '资料来源',
  'trust': '可信度',
  'word': '字辈',
  'rank': '排行',
  'birth': '出生日期',
  'death': '逝世日期',
  'native': '籍贯',
  'place': '出生地',
  'home': '居住地',
  'grave': '安葬地',
  'bio': '人物生平',
};
Widget portrait(String name, String? data, [double radius = 24]) =>
    Builder(builder: (context) {
      final image =
          mediaImageProvider(data, media: MediaScope.maybeOf(context));
      return CircleAvatar(
        radius: radius,
        backgroundColor: const Color(0xffe0ece5),
        foregroundColor: pine,
        foregroundImage: image,
        onForegroundImageError: image == null ? null : (_, __) {},
        child: image == null
            ? name.isEmpty
                ? const Icon(Icons.person_outline)
                : Text(name.characters.first)
            : null,
      );
    });

String summary(Person p) => [
      p.info['gender'],
      p.info['state'],
      age(p.info, DateTime.now()),
      p.info['native'],
    ].whereType<String>().where((e) => e.isNotEmpty && e != '未知').join(' · ');

class ProfileEditor extends StatefulWidget {
  final Person? person;
  final String title;
  final Map<String, String> defaults;
  final Set<String> branches;
  final Map<String, String>? draft;
  final ValueChanged<Map<String, String>?>? onDraft;
  final bool repeatable;
  const ProfileEditor(this.title, this.person,
      {super.key,
      this.onDraft,
      this.draft,
      this.repeatable = false,
      this.defaults = const {},
      this.branches = const {}});
  @override
  State<ProfileEditor> createState() => _Editor();
}

class _Editor extends State<ProfileEditor> with WidgetsBindingObserver {
  Timer? debounce;
  late final Map<String, TextEditingController> _controllers;
  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final k in const ['birth', 'lunarBirth', 'death', 'lunarDeath'])
        k: TextEditingController(text: f[k] ?? ''),
    };
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flush();
  }

  @override
  void dispose() {
    debounce?.cancel();
    for (final c in _controllers.values) {
      c.dispose();
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void flush() {
    if (debounce == null) return;
    debounce!.cancel();
    debounce = null;
    persist();
  }

  late final f = <String, String>{
    'name': widget.person?.name ?? '',
    'note': widget.person?.note ?? '',
    ...widget.defaults,
    ...?widget.person?.info,
    ...?widget.draft,
  }
    ..remove('_noAvatar')
    ..removeWhere((k, v) => k == 'avatar' && widget.draft?['_noAvatar'] == '1');
  int branchRevision = 0;
  bool picking = false;
  late bool dirty = widget.draft != null;
  bool again = false;
  void changed() {
    dirty = true;
    debounce?.cancel();
    if (widget.onDraft != null)
      debounce = Timer(const Duration(milliseconds: 450), flush);
  }

  void persist() {
    widget.onDraft?.call({
      for (final k in [
        'name',
        'note',
        'gender',
        'state',
        'avatar',
        ...labels.keys
      ])
        if (f.containsKey(k)) k: f[k]!,
      if (!f.containsKey('avatar')) '_noAvatar': '1'
    });
  }

  void message(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(s)));
  Future<void> photo() async {
    setState(() => picking = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result == null) return;
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        result.files.single.bytes!,
      );
      final desc = await ui.ImageDescriptor.encoded(buffer);
      final w = desc.width, h = desc.height;
      final codec = await desc.instantiateCodec(
        targetWidth: w >= h && w > 256 ? 256 : null,
        targetHeight: h > w && h > 256 ? 256 : null,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      desc.dispose();
      buffer.dispose();
      if (mounted)
        setState(() {
          f['avatar'] = base64Encode(data!.buffer.asUint8List());
          changed();
        });
    } catch (e, st) {
      diagnostics.record('profile.photo', e, st);
      if (mounted) message('无法读取头像，请换一张图片');
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  void save() {
    if (f['name']!.isEmpty) {
      message('请填写姓名');
      return;
    }
    final result = Map.of(f);
    if (result['state'] != '已故' &&
        ['death', 'grave', 'burial', 'lunarDeath', 'deathText']
            .any((key) => (result[key] ?? '').isNotEmpty)) {
      message('请先切回已故并核对、清空逝世和墓葬资料，再更改状态');
      return;
    }
    final error = checkDates(result);
    if (error != null) {
      message(error);
      return;
    }
    flush();
    if (again) result['_again'] = '1';
    Navigator.pop(context, result);
  }

  String? _lunarKeyFor(String k) =>
      k == 'birth' ? 'lunarBirth' : k == 'death' ? 'lunarDeath' : null;

  void _setFieldText(String k, String value) {
    f[k] = value;
    final c = _controllers[k];
    if (c != null && c.text != value) {
      c.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  void _syncLunar(String solarKey, String solarText) {
    final lunarKey = _lunarKeyFor(solarKey);
    if (lunarKey == null) return;
    final lunarText = solarToLunar(solarText);
    if (lunarText != null) _setFieldText(lunarKey, lunarText);
  }

  Future<void> _pickDate(String k) async {
    FocusScope.of(context).unfocus();
    final now = DateTime.now();
    final lastDate = DateTime(now.year, now.month, now.day);
    final firstDate = DateTime(1901, 1, 1);
    final existing = GeneDate.parse(f[k] ?? '');
    var initialDate = existing != null
        ? DateTime(existing.first.year, existing.first.month, existing.first.day)
        : lastDate;
    if (initialDate.isBefore(firstDate)) initialDate = firstDate;
    if (initialDate.isAfter(lastDate)) initialDate = lastDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: k == 'birth' ? '选择出生日期（阳历）' : '选择逝世日期（阳历）',
    );
    if (picked == null || !mounted) return;
    final formatted =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    setState(() {
      _setFieldText(k, formatted);
      _syncLunar(k, formatted);
      changed();
    });
  }

  Widget field(String k, String label, {int lines = 1, bool date = false}) {
    final controller = _controllers[k];
    return TextFormField(
      key: k == 'branch' ? ValueKey(branchRevision) : ValueKey(k),
      controller: controller,
      initialValue: controller == null ? f[k] : null,
      minLines: lines,
      maxLines: lines == 1 ? 1 : null,
      onChanged: (s) => setState(() {
        final trimmed = s.trim();
        final previous = f[k] ?? '';
        f[k] = trimmed;
        if (date && trimmed != previous) _syncLunar(k, trimmed);
        changed();
      }),
      decoration: InputDecoration(
        labelText: label,
        helperText: k.startsWith('lunar')
            ? (lunarHint(f[k] ?? '').isEmpty
                ? '数字农历可换算，如 2023-闰02-01；不会覆盖公历'
                : lunarHint(f[k]!))
            : null,
        helperMaxLines: 2,
        hintText: date ? '1956 或 1956-08 或 1956-08-16' : null,
        suffixIcon: date
            ? IconButton(
                key: ValueKey('${k}Picker'),
                tooltip: k == 'birth' ? '选择阳历出生日期' : '选择阳历逝世日期',
                icon: const Icon(Icons.calendar_today_outlined),
                onPressed: () => _pickDate(k),
              )
            : null,
        border: const OutlineInputBorder(),
        filled: true,
        fillColor: Colors.white,
      ),
    );
  }
  Widget choice(String k, String label, List<String> values) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          Wrap(
            spacing: 8,
            children: [
              for (final v in values)
                ChoiceChip(
                  label: Text(v),
                  selected: (f[k] ?? '未知') == v,
                  onSelected: (_) => setState(() {
                    f[k] = v;
                    changed();
                  }),
                ),
            ],
          ),
        ],
      );
  Widget calendar(String key) {
    final d = GeneDate.parse(f[key] ?? '');
    if (d == null || d.parts != 3 || d.first.year < 1901 || d.first.year > 2099)
      return const SizedBox.shrink();
    final t = d.first;
    final lunar = Solar.fromYmd(t.year, t.month, t.day).getLunar();
    return Text('公历换算 · 农历 ${lunar.toString()}',
        style: const TextStyle(color: pine));
  }

  Widget section(String name) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          name,
          style: const TextStyle(
            color: pine,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
      );
  @override
  Widget build(BuildContext context) {
    final dead = f['state'] == '已故';
    final years = age(f, DateTime.now());
    return PopScope(
        canPop: !dirty,
        onPopInvokedWithResult: (popped, _) async {
          if (popped || !dirty) return;
          final leave = await showDialog<Object>(
              context: context,
              builder: (c) =>
                  AlertDialog(title: const Text('放弃未保存的修改？'), actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c),
                        child: const Text('继续编辑')),
                    if (widget.onDraft != null)
                      TextButton(
                          onPressed: () => Navigator.pop(c, 'keep'),
                          child: const Text('保留草稿退出')),
                    TextButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('放弃修改'))
                  ]));
          if (leave == 'keep') flush();
          if (leave == true) {
            debounce?.cancel();
            debounce = null;
            widget.onDraft?.call(null);
          }
          if ((leave == true || leave == 'keep') && context.mounted)
            Navigator.pop(context);
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.title),
            actions: [
              TextButton(
                  onPressed: picking ? null : save, child: const Text('保存')),
            ],
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      portrait(f['name']!, f['avatar'], 34),
                      TextButton(
                        onPressed: picking ? null : photo,
                        child: Text(
                          f.containsKey('avatar') ? '更换头像' : '选择头像',
                        ),
                      ),
                      if (f.containsKey('avatar'))
                        IconButton(
                          tooltip: '移除头像',
                          onPressed: () => setState(() {
                            f.remove('avatar');
                            changed();
                          }),
                          icon: const Icon(Icons.close),
                        ),
                    ],
                  ),
                  section('基本信息'),
                  field('name', '姓名 *'),
                  if (widget.repeatable)
                    CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: again,
                        onChanged: (v) => setState(() => again = v ?? false),
                        title: const Text('保存后继续添加同一人的子女')),
                  choice('gender', '性别', ['男', '女', '未知']),
                  Row(
                    children: [
                      Expanded(child: field('word', '字辈')),
                      const SizedBox(width: 12),
                      Expanded(child: field('rank', '排行')),
                    ],
                  ),
                  field('alias', '谱名或曾用名'),
                  ExpansionTile(title: const Text('乳名、字与号'), children: [
                    for (final k in ['milk', 'courtesy', 'art'])
                      field(k, labels[k]!)
                  ]),
                  field('branch', '房支'),
                  if (widget.branches.isNotEmpty)
                    Wrap(spacing: 6, children: [
                      for (final branch in widget.branches)
                        ActionChip(
                            label: Text(branch),
                            onPressed: () => setState(() {
                                  branchRevision++;
                                  f['branch'] = branch;
                                  changed();
                                }))
                    ]),
                  section('生卒信息'),
                  choice('state', '生存状态', ['在世', '已故', '未知']),
                  const Text(
                    '可点右侧日历选择阳历，或手填年、年月、年月日；填完整阳历将自动写入农历',
                    style: TextStyle(fontSize: 12, color: pine),
                  ),
                  field('birth', '出生日期（阳历）', date: true),
                  calendar('birth'),
                  field('lunarBirth', '农历出生原文（可含时辰）'),
                  if (dead) field('death', '逝世日期（阳历）', date: true),
                  if (dead) ...[
                    calendar('death'),
                    field('lunarDeath', '农历逝世原文')
                  ],
                  if (years.isNotEmpty)
                    Text(years, style: const TextStyle(color: seal)),
                  section('地理信息'),
                  for (final k in [
                    'native',
                    'place',
                    'home',
                    if (dead) 'grave',
                  ])
                    field(k, labels[k]!),
                  section('生平与备注'),
                  field('bio', '人物生平', lines: 4),
                  field('note', '备注', lines: 3),
                  field('birthText', '出生考证（如约清末、年份不详）'),
                  if (dead) field('deathText', '逝世考证（如约 1935 年）'),
                  field('migration', '迁徙时间、起讫地点与原因', lines: 3),
                  if (dead) field('burial', '墓碑原文与位置坐标', lines: 3),
                  field('era', '历史纪年原文'),
                  field('source', '资料来源或卷页'),
                  choice('trust', '可信度', ['已考证', '口述', '待考', '未知']),
                ]
                    .map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: e,
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        ));
  }
}

String? solarToLunar(String raw) {
  final d = GeneDate.parse(raw.trim());
  if (d == null || d.parts != 3 || d.first.year < 1901 || d.first.year > 2099) {
    return null;
  }
  final t = d.first;
  final l = Solar.fromYmd(t.year, t.month, t.day).getLunar();
  final y = l.getYear().toString().padLeft(4, '0');
  final m = l.getMonth();
  final month = '${m < 0 ? '闰' : ''}${m.abs().toString().padLeft(2, '0')}';
  final day = l.getDay().toString().padLeft(2, '0');
  return '$y-$month-$day';
}

String lunarHint(String raw) {
  final m =
      RegExp(r'^(\d{4})[-年](闰?)(\d{1,2})[-月](\d{1,2})日?$').firstMatch(raw);
  if (m == null) return '';
  final year = int.parse(m[1]!),
      month = int.parse(m[3]!),
      day = int.parse(m[4]!);
  if (year < 1901 || year > 2099) return '已保留原文，换算仅支持 1901 至 2099 年';
  if (month < 1 || month > 12 || day < 1 || day > 30) return '请核对农历月日';
  try {
    final date =
        Lunar.fromYmd(year, m[2] == '闰' ? -month : month, day).getSolar();
    return '对应公历 ${date.toYmd()}';
  } catch (_) {
    return '请核对农历日期与闰月';
  }
}
