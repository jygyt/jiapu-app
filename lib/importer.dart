import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'book.dart';
import 'dates.dart';

Book spreadsheet(Uint8List bytes) {
  if (bytes.length > 20000000) throw const FormatException('请选择小于 20 MB 的文件');
  final zip = ZipDecoder().decodeBytes(bytes, verify: true);
  XmlDocument? xml(String name) {
    final f = zip.findFile(name);
    if (f == null) return null;
    if (f.size > 32000000) throw const FormatException('表格过大，请拆分');
    return XmlDocument.parse(utf8.decode(f.content));
  }

  final strings = xml('xl/sharedStrings.xml')
          ?.findAllElements('si')
          .map((x) => x.innerText)
          .toList() ??
      [];
  final sheet = xml('xl/worksheets/sheet1.xml');
  if (sheet == null) throw const FormatException('未找到第一张工作表');
  final b = Book('Excel 导入')..meta['offset'] = '1';
  final headers = <String, String>{};
  final links = <Person, Map<String, String>>{};
  final names = <String, List<Person>>{};
  for (final row in sheet.findAllElements('row')) {
    final values = <String, String>{};
    for (final (i, c) in row.findElements('c').indexed) {
      final col = c.getAttribute('r')?.replaceAll(RegExp('[0-9]'), '') ?? '$i';
      var v =
          c.getElement('v')?.innerText ?? c.getElement('is')?.innerText ?? '';
      if (c.getAttribute('t') == 's') v = strings[int.parse(v)];
      if (v.trim().isNotEmpty) values[col] = v.trim();
    }
    if (values.isEmpty) continue;
    if (headers.isEmpty) {
      headers.addAll(values);
      if (!headers.containsValue('姓名')) throw const FormatException('首行需要姓名列');
      continue;
    }
    final f = {for (final e in values.entries) headers[e.key]: e.value};
    final n = f['姓名'];
    final g = int.tryParse(f['世代'] ?? '1') ?? 0;
    if (n == null || n == '隐私成员' || g < 1 || g > 999)
      throw FormatException('请核对第 ${row.getAttribute("r")} 行姓名和世代，请勿导入脱敏表');
    final p = Person(n, g - 1, note: f['备注'] ?? '');
    for (final e in {
      '性别': 'gender',
      '房支': 'branch',
      '字辈': 'word',
      '出生': 'birth',
      '逝世': 'death',
      '籍贯': 'native',
      '历史纪年': 'era',
      '资料来源': 'source',
      '生平': 'bio',
      '排行': 'rank',
      '状态': 'state'
    }.entries) {
      if (f[e.key] != null) p.info[e.value] = f[e.key]!;
    }
    if (p.info.containsKey('death')) p.info['state'] = '已故';
    if (checkDates(p.info) != null ||
        ['birth', 'death'].any((k) =>
            p.info.containsKey(k) &&
            p.info[k]!.length > 4 &&
            !RegExp('[-./年月]').hasMatch(p.info[k]!)))
      throw FormatException('$n 日期请用文本格式，如 1980-05-16');
    b.people.add(p);
    (names[n] ??= []).add(p);
    links[p] = {'家长': f['家长'] ?? '', '配偶': f['配偶'] ?? ''};
  }
  if (b.people.isEmpty) throw const FormatException('没有成员');
  for (final entry in links.entries) {
    for (final e in entry.value.entries) {
      final p = entry.key, delta = e.key == '配偶' ? 0 : -1;
      for (final raw in e.value.split(RegExp('[,，、]'))) {
        final name = raw.trim();
        if (name.isEmpty) continue;
        final list = names[name] ?? [];
        if (list.length != 1)
          throw FormatException('${p.name} 的关系人 $name 缺失或重名，请先核对');
        final x = list.single;
        if (delta == 0 && b.links.contains((x.id, p.id, 0))) continue;
        final err = b.problem(p, x, delta);
        if (err != null) throw FormatException('${p.name} 与 $name：$err');
        b.connect(p, x, delta);
      }
    }
  }
  return b;
}

Book consolidate(Book source, Person keep, Person duplicate) {
  if (keep == duplicate || keep.level != duplicate.level)
    throw const FormatException('仅能合并同一世代的不同记录');
  final b = Book('${source.title}（去重）')..meta = Map.of(source.meta);
  if (source.trash.isNotEmpty ||
      source.meta.keys.any((k) => k.startsWith('pending:')))
    throw const FormatException('请先恢复回收站并核对待处理关系');
  final ids = <String, Person>{};
  for (final p in source.people.where((x) => x != duplicate)) {
    final copy = Person(p.name, p.level, note: p.note, key: p.id)
      ..info = Map.of(p.info);
    b.people.add(copy);
    ids[p.id] = copy;
  }
  for (final p in b.people) {
    for (final k in p.info.keys.toList()) {
      if (k.endsWith(' · ${duplicate.id}') || k == 'marriage:${duplicate.id}') {
        final next = k.replaceFirst(duplicate.id, keep.id);
        if (p == ids[keep.id] || p.info.containsKey(next))
          throw const FormatException('家庭档案冲突，请先核对');
        p.info[next] = p.info.remove(k)!;
      }
    }
  }
  for (final prefix in ['archive:个人相册:', 'archive:人生经历:', '行传:']) {
    final extra = b.meta.remove('$prefix${duplicate.id}');
    if (extra == null) continue;
    final key = '$prefix${keep.id}';
    final prior = b.meta[key];
    if (prior == null) {
      b.meta[key] = extra;
      continue;
    }
    if (prefix == '行传:') {
      if (extra != prior) b.meta[key] = '$prior\n\n另一份行传稿\n$extra';
    } else {
      b.meta[key] = jsonEncode(
          [...(jsonDecode(prior) as List), ...(jsonDecode(extra) as List)]);
    }
  }
  final primary = ids[keep.id]!;
  ids[duplicate.id] = primary;
  for (final e in duplicate.info.entries) {
    if ((primary.info[e.key] ?? '').isEmpty) primary.info[e.key] = e.value;
  }
  if (duplicate.note.isNotEmpty && duplicate.note != keep.note)
    primary.note += '\n${duplicate.note}';
  if (checkDates(primary.info) != null ||
      primary.info['state'] == '在世' && (primary.info['death'] ?? '').isNotEmpty)
    throw const FormatException('生卒资料冲突，请先核实');
  for (final e in source.links) {
    final a = ids[e.$1]!, c = ids[e.$2]!;
    if (b.links.contains((a.id, c.id, e.$3)) ||
        e.$3 == 0 && b.links.contains((c.id, a.id, 0))) continue;
    final err = b.problem(a, c, e.$3);
    if (err != null) throw FormatException('关系冲突：$err');
    b.connect(a, c, e.$3);
  }
  return b;
}
