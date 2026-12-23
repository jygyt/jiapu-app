import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/main.dart';
import 'package:flutter/material.dart';

void main() {
  testWidgets('窄屏首页、封面资料和五个入口', (t) async {
    await t.binding.setSurfaceSize(const Size(340, 740));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final lib = Library();
    final b = Book('陈氏家谱');
    lib.books.add(b);
    b.add('陈甲', '');
    String snapshot = '';
    await t.pumpWidget(
      App(lib, (s) async {
        snapshot = s;
      }),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('编辑封面'));
    await t.pumpAndSettle();
    for (final entry in {
      'title': '陈氏宗谱',
      'hall': '德星堂',
      'words': '世德志宏昌',
    }.entries) {
      final field = find.byKey(ValueKey(entry.key));
      await t.ensureVisible(field);
      await t.enterText(field, entry.value);
    }
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(Library.parse(snapshot).books.first.meta['hall'], '德星堂');
    expect(find.text('陈氏宗谱'), findsOneWidget);
    for (final name in ['族谱', '成员','传承', '更多', '首页']) {
      await t.tap(find.text(name).last);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
  });
  testWidgets('从已有成员补录另一位家长并解除关系', (t) async {
    final lib = Library();
    final b = Book('家谱');
    lib.books.add(b);
    final a = b.add('甲', '');
    b.add('乙', '', a, 0);
    final child = b.add('丙', '', a, 1);
    await t.pumpWidget(App(lib, (s) async {}));
    await t.pumpAndSettle();
    Future<void> tap(String s) async {
      final x = find.text(s).last;
      await t.ensureVisible(x);
      await t.pumpAndSettle();
      await t.tap(x);
      await t.pumpAndSettle();
    }

    await tap('族谱');
    await tap('丙');
    await tap('关联已有成员');
    await tap('父母');
    await tap('乙');
    await tap('确认');
    expect(b.parents(child), 2);
    await tap('丙');
    await t.tap(find.byTooltip('解除关系').last);
    await t.pumpAndSettle();
    await tap('确认');
    expect(b.parents(child), 1);
    expect(b.people.length, 3);
  });
  test('备份、恢复和删除关联', () {
    final lib = Library();
    final b = Book('家谱');
    lib.books.add(b);
    final p = b.add('甲', '');
    b.add('乙', '', p, -1);
    b.add('丙', '', p, 0);
    b.add('丁', '', p, 1);
    final copy = Library.parse(lib.encode());
    expect(copy.encode(), lib.encode());
    final book = copy.books.single;
    book.remove(book.people.first);
    expect(book.links, isEmpty);
    expect(book.people.length, 3);
    expect(() => Library.parse('{}'), throwsFormatException);
  });
  testWidgets('新建族谱、添加成员和子女、重新加载', (t) async {
    String snapshot = '';
    await t.pumpWidget(
      App(Library(), (s) async {
        snapshot = s;
      }),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    Future<void> enter(String name) async {
      await t.enterText(find.byType(TextFormField).first, name);
      await tap('保存');
    }

    await tap('新建族谱');
    await enter('陈氏');
    await tap('添加第一位成员');
    await enter('陈一');
    await tap('陈一');
    await tap('添加子女');
    await enter('陈二');
    expect(find.text('陈二'), findsOneWidget);
    expect(Library.parse(snapshot).books.single.links.single.$3, 1);
  });
}
