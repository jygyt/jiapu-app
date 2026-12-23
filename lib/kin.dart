import 'book.dart';
import 'dates.dart';

String sex(Person p, String m, String f, String unknown) =>
    switch (p.info['gender']) {
      '男' => m,
      '女' => f,
      _ => unknown,
    };
int senior(Person a, Person b) {
  final x = GeneDate.parse(a.info['birth'] ?? ''),
      y = GeneDate.parse(b.info['birth'] ?? '');
  if (x == null || y == null) return 0;
  return x.last.isBefore(y.first)
      ? 1
      : x.first.isAfter(y.last)
          ? -1
          : 0;
}

class Kin {
  final up = <Person, List<Person>>{},
      down = <Person, List<Person>>{},
      all = <Person, List<Person>>{};
  final roles = <(Person, Person), String>{};
  Kin(Book b) {
    final people = {for (final p in b.people) p.id: p};
    for (final e in b.careLinks()) {
      roles[(e.child, e.parent)] =
          {'收养': '养父母', '过继': '过继家长', '继亲': '继父母'}[e.kind]!;
      roles[(e.parent, e.child)] = '${e.kind}子女';
    }
    for (final (x, y, type) in b.links) {
      if (type == 0) {
        for (final (p, q) in [
          (people[x]!, people[y]!),
          (people[y]!, people[x]!)
        ]) {
          if (p.info['marriage:${q.id}'] == '离异') roles[(p, q)] = '前配偶';
        }
      }
      final a = people[x]!, c = people[y]!;
      (all[a] ??= []).add(c);
      (all[c] ??= []).add(a);
      if (type == 1) {
        (up[c] ??= []).add(a);
        (down[a] ??= []).add(c);
      }
    }
    for (final (a, c) in roles.keys) {
      if (!(all[a]?.contains(c) ?? false)) (all[a] ??= []).add(c);
    }
  }
  Map<Person, Person?> walk(Person start, Map<Person, List<Person>> graph) {
    final prev = <Person, Person?>{start: null}, q = [start];
    for (int i = 0; i < q.length; i++) {
      for (final n in graph[q[i]] ?? <Person>[]) {
        if (!prev.containsKey(n)) {
          prev[n] = q[i];
          q.add(n);
        }
      }
    }
    return prev;
  }

  List<Person> route(Person end, Map<Person, Person?> prev) {
    final result = <Person>[];
    if (prev.containsKey(end)) {
      for (Person? p = end; p != null; p = prev[p]) {
        result.add(p);
      }
    }
    return result.reversed.toList();
  }

  List<Person> common(Person a, Person b) {
    final x = walk(a, up), y = walk(b, up);
    final shared =
        x.keys.where((p) => p != a && p != b && y.containsKey(p)).toList();
    if (shared.isEmpty) return [];
    return shared.where((p) => p.level == shared.first.level).toList();
  }

  List<Person> path(Person a, Person b) {
    if (roles.containsKey((a, b))) return [a, b];
    final x = walk(a, up), y = walk(b, up);
    if (x.containsKey(b)) return route(b, x);
    if (y.containsKey(a)) return route(a, y).reversed.toList();
    final shared = x.keys.where(y.containsKey).firstOrNull;
    if (shared != null && !(all[a]?.contains(b) ?? false)) {
      return [...route(shared, x), ...route(shared, y).reversed.skip(1)];
    }
    return route(b, walk(a, all));
  }

  String edge(Person a, Person b) =>
      roles[(a, b)] ??
      (a.level == b.level
          ? sex(b, '丈夫', '妻子', '配偶')
          : a.level > b.level
              ? sex(b, '父亲', '母亲', '父母之一')
              : sex(b, '儿子', '女儿', '子女'));
  String label(List<Person> p) {
    if (p.isEmpty) return '未找到关联';
    if (p.length == 1) return '本人';
    final a = p.first, b = p.last;
    if (p.length == 2) return edge(a, b);
    if ([for (int i = 1; i < p.length; i++) roles[(p[i - 1], p[i])]]
        .any((x) => x != null)) {
      return [for (int i = 1; i < p.length; i++) edge(p[i - 1], p[i])]
          .join('的');
    }
    final code = [
      for (int i = 1; i < p.length; i++)
        p[i].level == p[i - 1].level
            ? 'S'
            : p[i].level < p[i - 1].level
                ? 'U'
                : 'D',
    ].join();
    final side = p[1].info['gender'];
    final order = senior(b, a);
    String sibling(String prefix) =>
        prefix +
        sex(
          b,
          order == 1
              ? '哥'
              : order == -1
                  ? '弟'
                  : '兄弟',
          order == 1
              ? '姐'
              : order == -1
                  ? '妹'
                  : '姐妹',
          '兄弟姐妹',
        );
    switch (code) {
      case 'UD':
        return sibling('');
      case 'UU':
        return side == '男'
            ? sex(b, '祖父', '祖母', '祖父母之一')
            : side == '女'
                ? sex(b, '外祖父', '外祖母', '外祖父母之一')
                : sex(b, '祖父或外祖父', '祖母或外祖母', '祖辈');
      case 'DD':
        return side == '男'
            ? sex(b, '孙子', '孙女', '孙辈')
            : side == '女'
                ? sex(b, '外孙', '外孙女', '外孙辈')
                : '孙辈';
      case 'UUD':
        final n = senior(b, p[1]);
        if (side == '男')
          return sex(
            b,
            n == 1
                ? '伯父'
                : n == -1
                    ? '叔父'
                    : '伯父或叔父',
            '姑母',
            '父亲的兄弟姐妹',
          );
        if (side == '女') return sex(b, '舅父', '姨母', '母亲的兄弟姐妹');
        return '父母的兄弟姐妹';
      case 'UUDD':
        final other = p[3].info['gender'];
        return sibling(
          side == '男' && other == '男'
              ? '堂'
              : side == '女' || other == '女'
                  ? '表'
                  : '堂或表',
        );
      case 'UDD':
        return sex(
          p[2],
          sex(b, '侄子', '侄女', '侄辈'),
          sex(b, '外甥', '外甥女', '外甥辈'),
          '兄弟姐妹的子女',
        );
      case 'SU':
        return sex(
          p[1],
          sex(b, '公公', '婆婆', '配偶的父母'),
          sex(b, '岳父', '岳母', '配偶的父母'),
          '配偶的父母',
        );
      case 'UUU':
        return sex(b, '曾祖父', '曾祖母', '曾祖辈');
      case 'UUUU':
        return sex(b, '高祖父', '高祖母', '高祖辈');
      case 'DDD':
        return sex(b, '曾孙', '曾孙女', '曾孙辈');
      case 'DDDD':
        return sex(b, '玄孙', '玄孙女', '玄孙辈');
      case 'UDS':
        final s = senior(p[2], a);
        return sex(
            p[2],
            s == 1
                ? '嫂子'
                : s == -1
                    ? '弟媳'
                    : '兄弟的配偶',
            s == 1
                ? '姐夫'
                : s == -1
                    ? '妹夫'
                    : '姐妹的配偶',
            '兄弟姐妹的配偶');
      case 'UUDS':
        if (side == '男' && p[3].info['gender'] == '女') return '姑父';
        if (side == '女') return sex(p[3], '舅母', '姨父', '母亲兄弟姐妹的配偶');
        return '父母兄弟姐妹的配偶';
      case 'DS':
        return sex(p[1], '儿媳', '女婿', '子女的配偶');
      case 'DU':
        return '共同家长';
    }
    if (!code.contains('S') && !code.contains('D'))
      return '上溯 ${p.length - 1} 代祖先';
    if (!code.contains('S') && !code.contains('U'))
      return '下传 ${p.length - 1} 代后人';
    if (code.contains('DU')) return '经共同家长关联';
    return code.contains('S') ? '经婚姻关联' : '旁系亲属';
  }
}
