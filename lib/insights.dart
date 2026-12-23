import 'book.dart';
import 'dates.dart';

class FamilyStats {
  final groups = <String, Map<String, int>>{};
  int complete = 0;
  final lifetimes = <int>[];
  final longest = <Person>[];
  final int count;
  FamilyStats(Book b, DateTime now) : count = b.people.length {
    final offset = b.offset;
    final linked = {
      for (final e in b.links) ...[e.$1, e.$2],
      for (final e in b.careLinks()) ...[e.child.id, e.parent.id]
    };
    void add(String group, String? value) {
      final items = groups[group] ??= {};
      final label = value == null || value.isEmpty ? '未填写' : value;
      items[label] = (items[label] ?? 0) + 1;
    }

    int maxAge = -1;
    for (final p in b.people) {
      final f = p.info;
      add('性别', f['gender']);
      add('生存状态', f['state']);
      add('房支', f['branch']);
      add('世代', '第 ${p.level + offset} 世');
      add('字辈', f['word']);
      final born = GeneDate.parse(f['birth'] ?? '');
      if (born != null) add('出生年代', '${born.first.year ~/ 10 * 10} 年代');
      if (linked.contains(p.id) &&
          [f['birth'], f['birthText'], f['lunarBirth']]
              .any((v) => v != null && v.isNotEmpty) &&
          ['男', '女'].contains(f['gender']) &&
          ['在世', '已故'].contains(f['state'])) complete++;
      final death = GeneDate.parse(f['death'] ?? '');
      final dead = f['state'] == '已故';
      final end =
          dead ? death?.first : DateTime.utc(now.year, now.month, now.day);
      if (born?.parts != 3 ||
          end == null ||
          dead && death?.parts != 3 ||
          end.isBefore(born!.first)) continue;
      final d = born.first;
      final n = end.year -
          d.year -
          ((end.month < d.month || end.month == d.month && end.day < d.day)
              ? 1
              : 0);
      if (dead) {
        lifetimes.add(n);
        if (n > maxAge) {
          longest.clear();
          maxAge = n;
        }
        if (n == maxAge) longest.add(p);
      } else if (f['state'] == '在世') {
        add(
            '在世年龄',
            n < 18
                ? '未满18岁'
                : n < 40
                    ? '18–39岁'
                    : n < 60
                        ? '40–59岁'
                        : n < 80
                            ? '60–79岁'
                            : '80岁及以上');
      }
    }
  }
  int get percent => count == 0 ? 0 : (100 * complete / count).round();
}

String narrative(Book b, Person p) {
  final f = p.info;
  final parents = <String>[], children = <String>[];
  final names = {for (final x in b.people) x.id: x.name};
  for (final (a, c, t) in b.links) {
    if (t != 1) continue;
    if (c == p.id) parents.add(names[a]!);
    if (a == p.id) children.add(names[c]!);
  }
  return [
    '${p.name}，${b.title}第${b.generation(p)}世。',
    for (final e in {
      'courtesy': '字',
      'art': '号',
      'branch': '房支为',
      'native': '籍贯为',
      'birth': '生于',
      'birthText': '出生考证记载为',
      'death': '卒于',
      'deathText': '逝世考证记载为',
      'grave': '安葬于'
    }.entries)
      if ((f[e.key] ?? '').isNotEmpty) '${e.value}${f[e.key]}。',
    if (parents.isNotEmpty) '家长为${parents.join("、")}。',
    if (children.isNotEmpty)
      '记载子女${children.length}人，分别为${children.join("、")}。',
    if ((f['bio'] ?? '').isNotEmpty) '\n${f["bio"]}',
    if ((f['source'] ?? '').isNotEmpty) '\n资料来源：${f["source"]}'
  ].join();
}
