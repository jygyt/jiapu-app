import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

final RegExp _mediaRefPattern = RegExp(r'^media:([a-f0-9]{64})$');

bool isMediaRef(String? value) =>
    value != null && _mediaRefPattern.hasMatch(value);

String? mediaRefId(String? value) =>
    value == null ? null : _mediaRefPattern.firstMatch(value)?[1];

String mediaSignature(String value) {
  if (isMediaRef(value)) return value;
  return 'media:${sha256.convert(base64Decode(value)).toString()}';
}

String uid() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class Person {
  final String id;
  String name, note;
  Map<String, String> info = {};
  int level;
  Person(this.name, this.level, {this.note = '', String? key})
      : id = key ?? uid();
  Map toJson() => {
        'id': id,
        'name': name,
        'note': note,
        'level': level,
        'info': info,
      };
}

const careTypes = ['收养', '继亲', '过继'];
typedef CareLink = ({Person parent, Person child, String kind});

class Book {
  void rename(Person p, String next) {
    if (p.name == next) return;
    for (final q in [...people, ...trash]) {
      for (final key in q.info.keys.toList()) {
        if (!key.endsWith(' · ${p.id}')) continue;
        final value = q.info[key]!;
        if (value.startsWith('${p.name} · '))
          q.info[key] = next + value.substring(p.name.length);
      }
    }
    p.name = next;
  }

  void unlink((String, String, int) link) {
    if (!links.remove(link) || link.$3 != 0) return;
    for (final (a, b) in [(link.$1, link.$2), (link.$2, link.$1)]) {
      final p = person(a);
      p.info.remove('婚姻 · $b');
      p.info.remove('marriage:$b');
    }
  }

  void removeCare(Person p, String key) {
    final parts = key.split(' · ');
    if (parts.length != 2) return;
    final kind = parts.first;
    if (!careTypes.contains(kind) && !careTypes.any((s) => kind == '$s 子女'))
      return;
    if (!p.info.containsKey(key)) return;
    final reverse = kind.endsWith(' 子女') ? kind.split(' ').first : '$kind 子女';
    final peer = people.where((x) => x.id == parts.last).firstOrNull;
    if (peer == null && trash.any((x) => x.id == parts.last))
      throw StateError('请先恢复对方档案');
    peer?.info.remove('$reverse · ${p.id}');
    p.info.remove(key);
  }

  List<CareLink> careLinks({void Function(Person, String)? report}) {
    final ids = {for (final p in people) p.id: p};
    final deleted = {for (final p in trash) p.id};
    final blood = {
      for (final (a, c, t) in links)
        if (t == 1) (a, c)
    };
    final result = <CareLink>[];
    for (final p in people) {
      for (final key in p.info.keys) {
        final pair = key.split(' · ');
        if (pair.length != 2) continue;
        final reverse = pair.first.endsWith(' 子女');
        final kind = reverse
            ? pair.first.substring(0, pair.first.length - 3)
            : pair.first;
        if (!careTypes.contains(kind) || deleted.contains(pair.last)) continue;
        final other = ids[pair.last];
        final reciprocal = reverse ? '$kind · ${p.id}' : '$kind 子女 · ${p.id}';
        if (other == null || !other.info.containsKey(reciprocal)) {
          report?.call(p, '$kind记录缺少对方档案或对应记录');
          continue;
        }
        if (reverse) continue;
        if (other.level != p.level - 1 ||
            blood.contains((other.id, p.id)) ||
            careTypes.any(
                (s) => s != kind && p.info.containsKey('$s · ${other.id}'))) {
          report?.call(p, '与${other.name}的$kind记录存在世代或亲子关系冲突');
          continue;
        }
        result.add((parent: other, child: p, kind: kind));
      }
    }
    return result;
  }

  int get earliest =>
      people.isEmpty ? 0 : people.map((p) => p.level).reduce(min);
  int get offset => int.tryParse(meta['offset'] ?? '') ?? 1 - earliest;
  int generation(Person p) => p.level + offset;
  String wordFor(int level) {
    final poem = (meta['words'] ?? '')
        .replaceAll(RegExp(r'[\s，。、,]+'), '')
        .runes
        .toList();
    final i = level + offset - (int.tryParse(meta['start'] ?? '') ?? 1);
    return i < 0 || i >= poem.length ? '' : String.fromCharCode(poem[i]);
  }

  Set<String> get branches => {
        ...meta.keys
            .where((s) => s.startsWith('branch:'))
            .map((s) => s.substring(7)),
        for (final p in people)
          if ((p.info['branch'] ?? '').isNotEmpty) p.info['branch']!
      };
  Map<String, String> suggest(Person? base, int delta) => {
        if (base != null && delta == 1) ...{
          'branch': base.info['branch'] ?? '',
          if ((base.info['native'] ?? '').isNotEmpty)
            'native': base.info['native']!
        },
        'word': wordFor((base?.level ?? 0) + delta)
      };

  Person? get me => people.where((p) => p.info['isSelf'] == '1').firstOrNull;
  void setSelf(Person? person) {
    for (final p in [...people, ...trash]) {
      p.info.remove('isSelf');
    }
    if (person != null) person.info['isSelf'] = '1';
  }

  Map<String, String> meta = {};
  String title;
  final people = <Person>[];
  // Parent first. A zero offset represents a spouse.
  final links = <(String, String, int)>[];
  final trash = <Person>[];
  final archived = <(String, String, int)>[];
  int parents(Person p) => links.where((e) => e.$3 == 1 && e.$2 == p.id).length;
  String? problem(Person a, Person b, int delta) {
    if (a.id == b.id) return '不能关联本人';
    if (links.any(
      (e) => e.$1 == a.id && e.$2 == b.id || e.$2 == a.id && e.$1 == b.id,
    )) return '两人已有直接关系';
    if (b.level - a.level != delta) return '两人世代不符';
    if (delta != 0) {
      final parent = delta > 0 ? a : b, child = delta > 0 ? b : a;
      if (careTypes.any((s) =>
          child.info.containsKey('$s · ${parent.id}') ||
          parent.info.containsKey('$s 子女 · ${child.id}')))
        return '已有非生亲记录，请先在家庭档案核对';
    }
    if (delta != 0 && parents(delta > 0 ? b : a) >= 2) return '已有两位家长，请先解除错误关系';
    if (delta == 0 &&
        links.any(
          (x) => x.$3 == 1 && x.$2 == a.id && links.contains((x.$1, b.id, 1)),
        )) return '同一父母的子女不能设为配偶';
    if (delta != 0) {
      final child = delta > 0 ? b : a, parent = delta > 0 ? a : b;
      for (final e in links.where(
        (e) => e.$3 == 0 && (e.$1 == child.id || e.$2 == child.id),
      )) {
        if (links.contains((parent.id, e.$1 == child.id ? e.$2 : e.$1, 1)))
          return '该关联会使配偶成为同一人的子女';
      }
    }
    return null;
  }

  void connect(Person a, Person b, int delta) {
    final issue = problem(a, b, delta);
    if (issue != null) throw StateError(issue);
    links.add(delta < 0 ? (b.id, a.id, 1) : (a.id, b.id, delta));
  }

  int restore(Person p) {
    if (!trash.contains(p)) throw StateError('不在回收站');
    if (meta.containsKey('offset') && generation(p) < 1)
      meta['offset'] = '${1 - p.level}';
    trash.remove(p);
    people.add(p);
    final active = {for (final x in people) x.id: x};
    int skipped = 0;
    for (final e in archived.toList()) {
      final a = active[e.$1], b = active[e.$2];
      if (a == null || b == null) continue;
      archived.remove(e);
      if (problem(a, b, e.$3) == null) {
        connect(a, b, e.$3);
      } else {
        meta['pending:${uid()}'] = jsonEncode([a.id, b.id, e.$3]);
        skipped++;
      }
    }
    return skipped;
  }

  Book(this.title);
  Person person(String id) => people.firstWhere((p) => p.id == id);
  Person add(String name, String note, [Person? base, int delta = 0]) {
    final p = Person(name, (base?.level ?? 0) + delta, note: note);
    if (base != null && delta < 0 && parents(base) >= 2)
      throw StateError("已有两位家长");
    people.add(p);
    if (base != null) {
      links.add(delta < 0 ? (p.id, base.id, 1) : (base.id, p.id, delta));
    }
    return p;
  }

  void remove(Person p) {
    trash.add(p);
    archived.addAll(links.where((e) => e.$1 == p.id || e.$2 == p.id));
    people.remove(p);
    links.removeWhere((e) => e.$1 == p.id || e.$2 == p.id);
  }

  Map toJson() => {
        'title': title,
        'meta': meta,
        'people': [...people, ...trash],
        'trash': trash.map((p) => p.id).toList(),
        'links': [
          for (final e in [...links, ...archived]) [e.$1, e.$2, e.$3],
        ],
      };
}

class Library {
  final books = <Book>[];
  String encode() => jsonEncode({'version': 3, 'books': books});
  static String attachChecksum(String encoded) {
    final root = jsonDecode(encoded);
    root['sha256'] = sha256.convert(utf8.encode(jsonEncode(root))).toString();
    return jsonEncode(root);
  }

  String backup() => attachChecksum(encode());

  String preview() => books
      .map((b) =>
          '${b.title} · ${b.people.length} 人，${b.links.length} 条关系，${b.people.where((p) => p.info.containsKey("avatar")).length} 张头像，回收站 ${b.trash.length} 人')
      .join('\n');
  static Library parse(String data, {bool allowMediaRefs = false}) {
    final root = jsonDecode(data);
    if (root.containsKey('sha256')) {
      final expected = root.remove('sha256');
      if (expected != sha256.convert(utf8.encode(jsonEncode(root))).toString())
        throw const FormatException('备份校验失败，文件可能已损坏');
    }
    if (![1, 2, 3].contains(root['version'])) throw const FormatException();
    final lib = Library();
    for (final item in root['books'] as List) {
      final b = Book(item['title']);
      b.meta = Map<String, String>.from(item['meta'] ?? {});
      final deleted =
          root['version'] == 3 ? Set<String>.from(item['trash']) : <String>{};
      final ids = <String, int>{};
      for (final row in item['people'] as List) {
        final p = Person(
          row['name'],
          row['level'],
          note: row['note'],
          key: row['id'] as String,
        );
        if (root['version'] != 1) {
          p.info = Map<String, String>.from(row['info']);
          p.info.remove('name');
          p.info.remove('note');
          if (p.info.containsKey('avatar')) {
            final avatar = p.info['avatar']!;
            if (!(allowMediaRefs && isMediaRef(avatar))) {
              base64Decode(avatar);
            }
          }
        }
        if (ids.containsKey(p.id) || p.name.trim().isEmpty)
          throw const FormatException();
        ids[p.id] = p.level;
        (deleted.contains(p.id) ? b.trash : b.people).add(p);
      }
      if (!ids.keys.toSet().containsAll(deleted))
        throw const FormatException('回收站记录不完整');
      for (final row in item['links'] as List) {
        final (String, String, int) e = (row[0], row[1], row[2]);
        if (e.$1 == e.$2 ||
            !ids.containsKey(e.$1) ||
            !ids.containsKey(e.$2) ||
            ![0, 1].contains(e.$3) ||
            ids[e.$2]! - ids[e.$1]! != e.$3) throw const FormatException();
        (deleted.contains(e.$1) || deleted.contains(e.$2)
                ? b.archived
                : b.links)
            .add(e);
      }
      if (b.title.trim().isEmpty) throw const FormatException();
      lib.books.add(b);
    }
    return lib;
  }
}

// Keep every SQLite row small and never split a UTF-16 surrogate pair.
int chunkEnd(String data, int start) {
  int end = min(data.length, start + 131072);
  if (end < data.length && (data.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return end;
}
