import 'dart:convert';
import 'book.dart';
import 'dates.dart';

bool validCoordinates(String text) {
  if (text.trim().isEmpty) return true;
  final parts = text.split(',');
  if (parts.length != 2) return false;
  final lat = double.tryParse(parts.first), lon = double.tryParse(parts.last);
  return lat != null && lon != null && lat.abs() <= 90 && lon.abs() <= 180;
}

List<(Person, String)> issues(Book b) {
  final result = <(Person, String)>[];
  final names = <String, List<Person>>{};
  final care = b.careLinks(report: (p, msg) => result.add((p, msg)));
  final linked = {
    for (final e in care) ...[e.parent.id, e.child.id],
    for (final e in b.links) ...[e.$1, e.$2]
  };
  final ids = {for (final p in b.people) p.id: p};
  final counts = <String, int>{};
  for (final e in b.links) {
    if (e.$3 == 1) counts[e.$2] = (counts[e.$2] ?? 0) + 1;
  }
  for (final p in b.people) {
    (names[p.name] ??= []).add(p);
    if (!linked.contains(p.id)) result.add((p, '没有亲属连线'));
    final issue = checkDates(p.info);
    if (issue != null) result.add((p, issue));
    if (['birth', 'birthText', 'lunarBirth']
        .every((k) => (p.info[k] ?? '').isEmpty)) result.add((p, '出生日期待补充'));
    final word = b.wordFor(p.level);
    if (word.isNotEmpty && word != p.info['word'])
      result.add((p, '请核对字辈，字辈诗对应「$word」'));
    if ((counts[p.id] ?? 0) > 2) result.add((p, '记录了超过两位家长'));
  }
  for (final group in names.values.where((g) => g.length > 1)) {
    for (final p in group) {
      result.add((p, '同名记录共 ${group.length} 条，请核对出生和亲属'));
    }
  }
  for (final e in b.links.where((e) => e.$3 == 1)) {
    final a = ids[e.$1]!, c = ids[e.$2]!;
    final x = GeneDate.parse(a.info['birth'] ?? ''),
        y = GeneDate.parse(c.info['birth'] ?? '');
    if (x == null || y == null) continue;
    if (x.first.isAfter(y.last)) {
      result.add((c, '家长 ${a.name} 出生晚于子女'));
    } else if (y.last.year - x.first.year < 12 ||
        y.first.year - x.last.year > 80) {
      result.add((c, '与家长 ${a.name} 的年龄差待核对'));
    }
  }
  return result;
}

List<Map<String, String>> parseRows(String text) {
  final rows = <Map<String, String>>[];
  for (final (i, line) in text.split('\n').indexed) {
    if (line.trim().isEmpty) continue;
    final parts = line.split(RegExp('[，,\t]')).map((e) => e.trim()).toList();
    if (parts.length > 4 || parts.first.isEmpty)
      throw FormatException('第 ${i + 1} 行请检查姓名和分隔符');
    while (parts.length < 4) {
      parts.add('');
    }
    final [name, gender, birth, note] = parts;
    if (!['', '男', '女', '未知'].contains(gender))
      throw FormatException('第 ${i + 1} 行性别应为男、女或未知');
    final data = {
      'name': name,
      'gender': gender.isEmpty ? '未知' : gender,
      'birth': birth,
      'note': note
    };
    final error = checkDates(data);
    if (error != null) throw FormatException('第 ${i + 1} 行$error');
    rows.add(data);
  }
  if (rows.isEmpty) throw const FormatException('请先填写至少一位成员');
  return rows;
}

List<Map<String, String>> records(Book b, String key) => [
      for (final item in jsonDecode(b.meta[key] ?? '[]'))
        Map<String, String>.from(item)
    ];
Book cloneBook(Book b) => Library.parse(
      jsonEncode({
        'version': 3,
        'books': [b]
      }),
      allowMediaRefs: true,
    ).books.single;

class MergePlan {
  final Book base, other;
  final conflicts = <String>[], blocked = <String>[];
  final fresh = <Person>[];
  final matches = <String, Person>{};
  final incoming = <String, Person>{};
  final conflictFields = <String, (String, String)>{};
  final int shift;
  MergePlan(this.base, this.other, {Person? local, Person? remote})
      : shift = local != null && remote != null
            ? local.level - remote.level
            : other.offset - base.offset {
    final byId = {for (final p in base.people) p.id: p};
    for (final x in other.people) {
      final y = x == remote ? local : byId[x.id];
      if (y == null) {
        if (base.trash.any((p) => p.id == x.id)) {
          blocked.add('${x.name} 在本地回收站');
          continue;
        }
        fresh.add(x);
        continue;
      }
      if (y.level != x.level + shift || matches.values.contains(y)) {
        blocked.add('${x.name} 世代或映射冲突');
        continue;
      }
      matches[x.id] = y;
      incoming[x.id] = x;
      for (final key
          in {'name', 'note', ...x.info.keys}.difference({'isSelf'})) {
        final l = value(y, key), r = value(x, key);
        final different = key == 'avatar' && l.isNotEmpty && r.isNotEmpty
            ? mediaSignature(l) != mediaSignature(r)
            : l != r;
        if (l.isNotEmpty && r.isNotEmpty && different) {
          final token = '${x.id}:$key';
          conflicts.add(token);
          conflictFields[token] = (x.id, key);
        }
      }
    }
  }
  static String value(Person p, String key) => key == 'name'
      ? p.name
      : key == 'note'
          ? p.note
          : p.info[key] ?? '';
  Book build(Set<String> useRemote, List<String> skipped) {
    final b = cloneBook(base);
    if (base.people.isEmpty && other.people.isNotEmpty) {
      b.meta['offset'] = '${other.offset - shift}';
    }
    final ids = <String, Person>{};
    for (final e in matches.entries) {
      final p = b.person(e.value.id), x = incoming[e.key]!;
      ids[x.id] = p;
      for (final k in {'name', 'note', ...x.info.keys}.difference({'isSelf'})) {
        final r = value(x, k);
        if (r.isEmpty ||
            value(p, k).isNotEmpty && !useRemote.contains('${x.id}:$k'))
          continue;
        if (k == 'name') {
          b.rename(p, r);
        } else if (k == 'note') {
          p.note = r;
        } else {
          p.info[k] = r;
        }
      }
    }
    for (final p in ids.values) {
      if (p.info['state'] != '已故') {
        for (final k in [
          'death',
          'grave',
          'lunarDeath',
          'burial',
          'deathText'
        ]) {
          if ((p.info[k] ?? '').isNotEmpty) {
            skipped.add('${p.name} 生存状态与逝世资料冲突，保留本地生卒信息');
            final original = base.person(p.id);
            for (final field in [
              'state',
              'death',
              'grave',
              'lunarDeath',
              'burial',
              'deathText'
            ]) {
              p.info.remove(field);
              if (original.info.containsKey(field))
                p.info[field] = original.info[field]!;
            }
            break;
          }
        }
      }
    }
    for (final x in fresh) {
      final p = Person(x.name, x.level + shift, note: x.note, key: x.id)
        ..info = Map.of(x.info)
        ..removeSelf();
      b.people.add(p);
      ids[p.id] = p;
    }
    for (final entry in matches.entries) {
      if (entry.key == entry.value.id) continue;
      for (final p in ids.values) {
        for (final k in p.info.keys.toList()) {
          if (k.endsWith(' · ${entry.key}') || k == 'marriage:${entry.key}') {
            final newKey =
                k.substring(0, k.length - entry.key.length) + entry.value.id;
            if (p.info.containsKey(newKey) && p.info[newKey] != p.info[k])
              throw const FormatException('家庭关系冲突，请先核对');
            p.info[newKey] = p.info.remove(k)!;
          }
        }
      }
    }
    for (final p in ids.values) {
      final issue = checkDates(p.info);
      if (issue != null) throw FormatException('${p.name} 的合并资料有误，$issue');
      if (b.generation(p) < 1) throw const FormatException('请先在族谱资料校准世代');
    }
    for (final e in other.links) {
      final a = ids[e.$1], c = ids[e.$2];
      if (a == null || c == null) continue;
      if (b.links.contains((a.id, c.id, e.$3)) ||
          e.$3 == 0 && b.links.contains((c.id, a.id, 0))) continue;
      final issue = b.problem(a, c, e.$3);
      if (issue != null) {
        skipped.add('${a.name} / ${c.name} · $issue');
        continue;
      }
      b.connect(a, c, e.$3);
    }
    return b;
  }
}

extension on Person {
  void removeSelf() => info.remove('isSelf');
}

String prepareScan(String text) => text
    .split('\n')
    .map((s) {
      final line = s.trim().replaceAll(RegExp(r'^[0-9]+[、.)]\s*'), '');
      final m = RegExp(
              r'^([\u3400-\u9fff·]{2,6})[，,\s]+(男|女)[，,\s]+([0-9]{4})(?:年生|年)?$')
          .firstMatch(line);
      return m == null ? line : '${m[1]}，${m[2]}，${m[3]}';
    })
    .where((s) => s.isNotEmpty)
    .join('\n');
