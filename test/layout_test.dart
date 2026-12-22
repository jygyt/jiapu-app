import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/layout.dart';
import 'package:jiapu/tree.dart';
import 'package:jiapu/book.dart';
import 'package:flutter/material.dart';

void main() {
  test('夫妻同行，后代按房分组，高亮排除旁系', () {
    final lib = Library();
    final b = Book('谱');
    lib.books.add(b);
    final a = b.add('祖', '');
    final x = b.add('甲', '', a, 1);
    final y = b.add('乙', '', a, 1);
    final u = b.add('丙', '', x, 1);
    final v = b.add('丁', '', y, 1);
    final spouse = b.add('戊', '', x, 0);
    b.connect(spouse, u, 1);
    final l = Pedigree(b, {});
    expect(
      l.points[u.id]!.dx,
      (l.points[x.id]!.dx + l.points[spouse.id]!.dx) / 2,
    );
    expect(l.points[v.id]!.dx, greaterThan(l.points[u.id]!.dx));
    expect(l.lineage(x.id), {x.id, a.id, u.id});
    expect(l.lineage(u.id), {u.id, x.id, spouse.id, a.id});
    final reduced = Pedigree(b, {x.id});
    expect(reduced.points.containsKey(u.id), false);
    expect(reduced.points.containsKey(v.id), true);
    b.setSelf(x);
    b.setSelf(y);
    expect(Library.parse(lib.encode()).books.single.me!.id, y.id);
  });
  testWidgets('收起后定位本人会展开本人所在分支', (t) async {
    final b = Book('谱');
    final a = b.add('甲', '');
    final x = b.add('乙', '', a, 1);
    b.setSelf(x);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Tree(b, a, (_) {}))));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('折叠后代'));
    await t.pumpAndSettle();
    expect(find.text('乙'), findsNothing);
    await t.tap(find.text('本人'));
    await t.pumpAndSettle();
    expect(find.text('乙'), findsOneWidget);
    await t.tap(find.text('直系高亮'));
    await t.pumpAndSettle();
    expect(t.widget<FilterChip>(find.byType(FilterChip)).selected, true);
  });
}
