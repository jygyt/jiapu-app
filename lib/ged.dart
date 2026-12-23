import 'book.dart';
import 'dates.dart';

const months = [
  'JAN',
  'FEB',
  'MAR',
  'APR',
  'MAY',
  'JUN',
  'JUL',
  'AUG',
  'SEP',
  'OCT',
  'NOV',
  'DEC'
];
String gedDate(GeneDate d) => [
      if (d.parts == 3) d.first.day,
      if (d.parts >= 2) months[d.first.month - 1],
      d.first.year
    ].join(' ');
String? localDate(String raw) {
  final parts = raw.toUpperCase().split(RegExp(r'\s+')).reversed.toList();
  if (parts.length > 3) return null;
  final s = [
    parts.first,
    if (parts.length >= 2)
      (months.indexOf(parts[1]) + 1).toString().padLeft(2, '0'),
    if (parts.length == 3) parts[2].padLeft(2, '0')
  ].join('-');
  return GeneDate.parse(s) == null ? null : s;
}

String exportGed(Book b, bool hide) {
  final ids = {for (final (i, p) in b.people.indexed) p.id: '@I${i + 1}@'};
  final people = {for (final p in b.people) p.id: p};
  final refs = <String, List<String>>{};
  final families = StringBuffer();
  final parents = <String, List<String>>{};
  final groups = <(String, String?), List<String>>{};
  (String, String?) pair(String a, String c) =>
      a.compareTo(c) < 0 ? (a, c) : (c, a);
  for (final (a, c, k) in b.links) {
    if (k == 0) {
      groups[pair(a, c)] = [];
    } else {
      (parents[c] ??= []).add(a);
    }
  }
  for (final e in parents.entries) {
    final ps = e.value;
    if (ps.length > 2) throw const FormatException('请先核对超过两位家长的记录');
    if (ps.length == 2 && groups.containsKey(pair(ps.first, ps.last))) {
      groups[pair(ps.first, ps.last)]!.add(e.key);
    } else {
      for (final p in ps) {
        (groups[(p, null)] ??= []).add(e.key);
      }
    }
  }
  int count = 0;
  for (final e in groups.entries) {
    final f = '@F${++count}@';
    families.writeln('0 $f FAM');
    final ps = [e.key.$1, if (e.key.$2 != null) e.key.$2!];
    bool female(String id) => people[id]!.info['gender'] == '女';
    if (ps.length == 2 &&
        (female(ps.first) || people[ps.last]!.info['gender'] == '男')) {
      final a = ps.removeAt(0);
      ps.add(a);
    }
    for (final (i, id) in ps.indexed) {
      families.writeln(
          '1 ${i == 1 || ps.length == 1 && female(id) ? "WIFE" : "HUSB"} ${ids[id]}');
      (refs[id] ??= []).add('1 FAMS $f');
    }
    for (final id in e.value) {
      families.writeln('1 CHIL ${ids[id]}');
      (refs[id] ??= []).add('1 FAMC $f');
    }
  }
  final out = StringBuffer('0 HEAD\n1 GEDC\n2 VERS 7.0\n');
  for (final p in b.people) {
    final mask = hide && p.info['state'] != '已故';
    final name = mask
        ? '隐私成员'
        : p.name
            .replaceAll(RegExp(r'[\r\n/]'), ' ')
            .replaceFirst(RegExp(r'^@'), '@@');
    out.writeln('0 ${ids[p.id]} INDI');
    out.writeln('1 NAME $name');
    if (!mask) {
      final gender = {'男': 'M', '女': 'F'}[p.info['gender']];
      if (gender != null) out.writeln('1 SEX $gender');
      for (final k in ['birth', 'death']) {
        final d = GeneDate.parse(p.info[k] ?? '');
        if (d != null) {
          out.writeln('1 ${k == "birth" ? "BIRT" : "DEAT"}');
          out.writeln('2 DATE ${gedDate(d)}');
        } else if (k == 'death' && p.info['state'] == '已故') {
          out.writeln('1 DEAT Y');
        }
      }
    }
    for (final r in refs[p.id] ?? <String>[]) {
      out.writeln(r);
    }
  }
  return '$out${families}0 TRLR\n';
}

Book importGed(String text) {
  final b = Book('GEDCOM 导入');
  final persons = <String, Person>{},
      families = <String, Map<String, List<String>>>{};
  Person? current;
  Map<String, List<String>>? family;
  String event = '';
  bool end = false;
  final refs = <String>{};
  for (final raw in text.replaceFirst('\ufeff', '').split(RegExp(r'[\r\n]+'))) {
    final m = RegExp(r'^(\d+) (?:(@[^ ]+@) )?([A-Z_0-9]+)(?: (.*))?$')
        .firstMatch(raw.trim());
    if (m == null) {
      if (raw.trim().isEmpty) continue;
      throw const FormatException('无法识别 GEDCOM 行');
    }
    final tag = m[3]!, v = m[4] ?? '', id = m[2];
    if (m[1] == '0') {
      current = null;
      family = null;
      event = '';
      if (tag == 'TRLR') end = true;
      if (tag == 'INDI' || tag == 'FAM') {
        if (id == null || !refs.add(id))
          throw const FormatException('缺少或重复的标识');
        if (tag == 'INDI') {
          current = Person('未具名', 0);
          persons[id] = current;
        } else {
          family = {};
          families[id] = family;
        }
      }
    } else if (m[1] == '1') {
      event = tag;
      if (family != null && ['HUSB', 'WIFE', 'CHIL'].contains(tag))
        (family[tag] ??= []).add(v);
      if (current == null) continue;
      if (tag == 'NAME' &&
          current.name == '未具名' &&
          v.replaceAll('/', '').trim().isNotEmpty)
        current.name =
            v.replaceAll('/', '').trim().replaceFirst(RegExp('^@@'), '@');
      if (tag == 'SEX')
        current.info['gender'] = {'M': '男', 'F': '女'}[v] ?? '未知';
      if (tag == 'DEAT') current.info['state'] = '已故';
      if (tag == 'ADOP') throw const FormatException('含收养事件，请使用原软件核对后转换');
    } else if (m[1] == '2' && tag == 'PEDI' && v != 'BIRTH') {
      throw const FormatException('存在非生亲标记，已停止导入');
    } else if (m[1] == '2' &&
        tag == 'DATE' &&
        current != null &&
        ['BIRT', 'DEAT'].contains(event)) {
      final k = event == 'BIRT' ? 'birth' : 'death', d = localDate(v);
      current.info[d == null ? '${k}Text' : k] = d ?? v;
    }
  }
  if (!end || persons.isEmpty) throw const FormatException('文件不完整或没有成员');
  b.people.addAll(persons.values);
  final graph = <Person, List<(Person, int)>>{};
  final edges = <(Person, Person, int)>[];
  void add(String x, String y, int delta) {
    final a = persons[x], c = persons[y];
    if (a == null || c == null || a == c)
      throw const FormatException('家庭记录引用错误');
    (graph[a] ??= []).add((c, delta));
    (graph[c] ??= []).add((a, -delta));
    edges.add((a, c, delta));
  }

  for (final f in families.values) {
    final ps = <String>[...?f['HUSB'], ...?f['WIFE']];
    if (ps.length > 2) throw const FormatException('家庭成员冲突');
    if (ps.length == 2) add(ps.first, ps.last, 0);
    for (final ch in f['CHIL'] ?? <String>[]) {
      for (final p in ps) {
        add(p, ch, 1);
      }
    }
  }
  final seen = <Person>{};
  for (final p in b.people) {
    if (!seen.add(p)) continue;
    final q = [p];
    for (int i = 0; i < q.length; i++) {
      for (final (c, d) in graph[q[i]] ?? <(Person, int)>[]) {
        final level = q[i].level + d;
        if (seen.add(c)) {
          c.level = level;
          q.add(c);
        } else if (c.level != level) {
          throw const FormatException('世代存在冲突');
        }
      }
    }
    final low = q.map((x) => x.level).reduce((a, b) => a < b ? a : b);
    for (final x in q) {
      x.level -= low;
    }
  }
  final done = <(String, String)>{};
  for (final (a, c, d) in edges) {
    if (!done.add((a.id, c.id)) || done.contains((c.id, a.id))) continue;
    final issue = b.problem(a, c, d);
    if (issue != null) throw FormatException(issue);
    b.connect(a, c, d);
  }
  return b;
}
