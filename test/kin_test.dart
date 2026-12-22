import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/kin.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/main.dart';

void main() {
  test('堂表亲、长幼、祖辈与断开的分支', () {
    final b = Book('谱');
    final g = b.add('祖', '')..info['gender'] = '男';
    final f = b.add('父', '', g, 1)..info['gender'] = '男';
    final u = b.add('叔', '', g, 1)..info['gender'] = '男';
    final x = b.add('我', '', f, 1)..info['birth'] = '1990';
    final y = b.add('亲', '', u, 1)..info['gender'] = '女';
    final z = b.add('独立', '');
    final k = Kin(b);
    String label(Person a, Person b) => k.label(k.path(a, b));
    expect(label(x, y), '堂姐妹');
    expect(label(x, g), '祖父');
    expect(k.common(x, y), [g]);
    expect(label(x, z), '未找到关联');
    y.info['birth'] = '1988';
    expect(label(x, y), '堂姐');
    u.info['gender'] = '女';
    expect(label(x, y), '表姐');
    expect(label(x, u), '姑母');
    y.info['birth'] = '1990-03';
    expect(label(x, y), '表姐妹');
  });
  test('双方祖先和婚姻路径', () {
    final b = Book('谱');
    final a = b.add('甲', '');
    final s = b.add('乙', '', a, 0);
    final x = b.add('丙', '', a, 1), y = b.add('丁', '', a, 1);
    b.connect(s, x, 1);
    b.connect(s, y, 1);
    final k = Kin(b);
    expect(k.common(x, y), [a, s]);
    expect(k.label(k.path(a, s)), '配偶');
    expect(k.walk(x, k.up).containsKey(y), false);
  });
  testWidgets('查询两人并互换', (t) async {
    final lib = Library();
    final b = Book('谱');
    lib.books.add(b);
    final a = b.add('甲', '')..info['gender'] = '男';
    b.add('乙', '', a, 1)..info['gender'] = '女';
    await t.pumpWidget(App(lib, (s) async {}));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('亲属关系'));
    await t.pumpAndSettle();
    await t.tap(find.text('选择另一位成员'));
    await t.pumpAndSettle();
    await t.tap(find.text('乙').last);
    await t.pumpAndSettle();
    expect(find.text('女儿'), findsOneWidget);
    await t.tap(find.text('互换'));
    await t.pumpAndSettle();
    expect(find.text('父亲'), findsOneWidget);
  });
}
