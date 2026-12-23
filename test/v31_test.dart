import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/kin.dart';
import 'package:jiapu/records.dart';
import 'package:jiapu/tree.dart';
import 'package:jiapu/publish.dart';
import 'package:jiapu/importer.dart';

void main() {
  late Book b;
  late Person a, c;
  setUp(() {
    a = Person('林', 0);
    c = Person('叶', 1);
    b = Book('家谱')..people.addAll([a, c]);
    a.info['继亲 子女 · ${c.id}'] = '叶';
    c.info['继亲 · ${a.id}'] = '林';
  });
  test('非生亲独立于血缘，双向禁止重复登记', () {
    expect(b.careLinks().single.kind, '继亲');
    expect(b.problem(a, c, 1), isNotNull);
    expect(b.problem(c, a, -1), isNotNull);
    expect(issues(b).any((x) => x.$2 == '没有亲属连线'), isFalse);
    expect(Kin(b).up, isEmpty);
    b.remove(c);
    expect(b.careLinks(), isEmpty);
    expect(issues(b).any((x) => x.$2.contains('缺少对方')), isFalse);
    b.restore(c);
    expect(cloneBook(b).careLinks().single.kind, '继亲');
  });
  test('单边和冲突记录提示核对', () {
    a.info.clear();
    expect(b.careLinks(), isEmpty);
    expect(issues(b).any((x) => x.$2.contains('缺少对方')), isTrue);
    a.info['继亲 子女 · ${c.id}'] = '叶';
    b.links.add((a.id, c.id, 1));
    expect(b.careLinks(), isEmpty);
    expect(issues(b).any((x) => x.$2.contains('冲突')), isTrue);
  });
  test('从家长侧移除对应记录，保留其他关系', () {
    final parent = Person('青', 0);
    b.people.add(parent);
    b.connect(parent, c, 1);
    b.removeCare(a, '继亲 子女 · ${c.id}');
    expect(c.info, isEmpty);
    expect(a.info, isEmpty);
    expect(b.links.single, (parent.id, c.id, 1));
    expect(b.people.length, 3);
  });
  test('去重后关联指向保留人物', () {
    final p = Person('林', 0);
    b.people.add(p);
    final merged = consolidate(b, p, a);
    expect(merged.careLinks().single.parent.id, p.id);
  });
  testWidgets('谱图开关和只读定位', (tester) async {
    Widget page(Person p) =>
        MaterialApp(home: Scaffold(body: Tree(b, p, (_) {})));
    await tester.pumpWidget(page(a));
    Lines painter() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<Lines>()
        .single;
    expect(painter().care.length, 1);
    await tester.tap(find.text('非生亲连线'));
    await tester.pumpAndSettle();
    expect(painter().care, isEmpty);
    await tester.pumpWidget(page(c));
    expect(tester.getCenter(find.text('叶')).dy, lessThan(340));
    expect(b.careLinks().length, 1);
  });
  testWidgets('仅完整版长图绘制非生亲', (tester) async {
    await tester.runAsync(() async {
      final private = await Publication(b).png();
      final full = await Publication(b, hide: false).png();
      a.info.clear();
      c.info.clear();
      expect(await Publication(b).png(), orderedEquals(private));
      expect(
          await Publication(b, hide: false).png(), isNot(orderedEquals(full)));
    });
  });
}
