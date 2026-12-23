import 'dart:math';
import 'dart:ui';

import 'book.dart';

class Family {
  final members = <String>[];
  final children = <Family>[];
  final parents = <Family>{};
  double span = 0;
  String get key => members.first;
}

class Pedigree {
  final families = <String, Family>{};
  final parents = <String, List<String>>{};
  final children = <String, List<String>>{};
  final points = <String, Offset>{};
  final visible = <Family>[];
  late final Size size;
  late final int first;
  static const step = 146.0;
  Pedigree(Book book, Set<String> folded) {
    final people = {for (final p in book.people) p.id: p};
    first = people.values.map((p) => p.level).reduce(min);
    final peers = <String, Set<String>>{};
    void pair(String a, String b) {
      (peers[a] ??= {}).add(b);
      (peers[b] ??= {}).add(a);
    }

    for (final (a, b, type) in book.links) {
      if (type == 0) {
        pair(a, b);
      } else {
        (parents[b] ??= []).add(a);
        (children[a] ??= []).add(b);
      }
    }
    // Co-parents share space without inferring a marriage.
    for (final group in parents.values) {
      for (final id in group.skip(1)) {
        pair(group.first, id);
      }
    }
    final ordered = people.keys.toList();
    if (people.values.any((p) => p.info.containsKey('order'))) {
      final initial = {for (final (i, id) in ordered.indexed) id: i};
      int rank(String id) =>
          int.tryParse(people[id]!.info['order'] ?? '') ?? 999999;
      ordered.sort((a, b) => rank(a) != rank(b)
          ? rank(a).compareTo(rank(b))
          : initial[a]!.compareTo(initial[b]!));
    }
    for (final id in ordered) {
      if (families.containsKey(id)) continue;
      final f = Family();
      final queue = [id];
      for (int i = 0; i < queue.length; i++) {
        final key = queue[i];
        if (families.containsKey(key)) continue;
        families[key] = f;
        f.members.add(key);
        queue.addAll(peers[key] ?? []);
      }
    }
    final all = families.values.toSet();
    final roots = <Family>[];
    for (final f in all) {
      for (final id in f.members) {
        for (final p in parents[id] ?? <String>[]) {
          f.parents.add(families[p]!);
        }
      }
      if (f.parents.isEmpty) {
        roots.add(f);
      } else {
        f.parents.first.children.add(f);
      }
    }
    // Each group occupies one slot even if partners have different ancestors.
    double measure(Family f) {
      final descendants = folded.contains(f.key)
          ? 0.0
          : f.children.fold<double>(0, (sum, x) => sum + measure(x));
      return f.span = max(step * f.members.length + 26, descendants);
    }

    final width = roots.fold<double>(0, (sum, x) => sum + measure(x));
    final last = people.values.map((p) => p.level).reduce(max);
    size = Size(width + 440, (last - first) * 184.0 + 640);
    void place(Family f, double left) {
      visible.add(f);
      final mid = left + f.span / 2;
      for (final (i, id) in f.members.indexed) {
        points[id] = Offset(
          mid + (i - (f.members.length - 1) / 2) * step,
          300 + (people[id]!.level - first) * 184.0,
        );
      }
      if (folded.contains(f.key)) return;
      var x = mid - f.children.fold<double>(0, (s, c) => s + c.span) / 2;
      for (final child in f.children) {
        place(child, x);
        x += child.span;
      }
    }

    double x = 220;
    for (final f in roots) {
      place(f, x);
      x += f.span;
    }
  }
  Set<String> lineage(String id) {
    final result = {id};
    for (final graph in [parents, children]) {
      final todo = [id];
      while (todo.isNotEmpty) {
        for (final item in graph[todo.removeLast()] ?? <String>[]) {
          if (result.add(item)) todo.add(item);
        }
      }
    }
    return result;
  }
}
