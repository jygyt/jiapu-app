import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'package:sqlite3/open.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/records.dart';
import 'package:jiapu/kin.dart';
import 'package:jiapu/tree.dart';
import 'package:jiapu/storage.dart';

void main() {
  testWidgets('连续录入两位子女，继承非空籍贯且各自保存', (t) async {
    final b = Book('陈氏');
    final parent = b.add('陈一', '')..info['native'] = '长沙';
    await t.pumpWidget(App(Library()..books.add(b), (s) async {}));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final f = find.text(label).last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap('族谱');
    await tap('陈一');
    await tap('添加子女');
    await t.enterText(find.byKey(const ValueKey('name')), '陈二');
    await tap('保存后继续添加同一人的子女');
    await tap('保存');
    await t.enterText(find.byKey(const ValueKey('name')), '陈三');
    await tap('保存');
    expect(b.people.length, 3);
    expect(b.links.map((e) => e.$1), everyElement(parent.id));
    expect(b.people.map((p) => p.info['native']), everyElement('长沙'));
  });

  test('按日保留七个修改日与近期八次、重启读取草稿并隔离族谱', () async {
    if (Platform.isWindows)
      open.overrideFor(
          OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/db';
    var store = await LocalStore.open(path);
    final lib = await store.load();
    final b = Book('原谱');
    lib.books.add(b);
    await store.save(lib.encode(), clock: DateTime(2025, 1, 1));
    for (int i = 1; i <= 10; i++) {
      for (int j = 0; j < 10; j++) {
        b.title = '$i-$j';
        await store.save(lib.encode(), clock: DateTime(2025, 1, i, 10, j));
      }
    }
    await store.saveDraft('1', {'name': '甲'});
    await store.db.close();
    store = await LocalStore.open(path);
    final stamps = await store.history();
    expect(stamps.length, 14);
    expect((await store.snapshot(stamps.last)).books.single.title, '4-8');
    expect((await store.draft('1'))!['name'], '甲');
    expect(await store.draft('2'), isNull);
    await store.saveDraft('1', null);
    expect(await store.draft('1'), isNull);
    await store.db.close();
    dir.deleteSync(recursive: true);
  });
  test('跨谱纪念日去重和过滤已过时间', () {
    final lib = Library();
    for (final title in ['甲', '乙']) {
      final b = Book(title);
      lib.books.add(b);
      for (final birth in ['1990-01-01', '1990-01-02']) {
        b.add('林', '')..info = {'state': '在世', 'birth': birth};
      }
    }
    expect(reminderTimes(lib, DateTime(2025, 1, 1, 10)),
        [DateTime(2025, 1, 2, 9).millisecondsSinceEpoch]);
  });
  test('坐标边界与非数字', () {
    expect(validCoordinates('30.2,120.1'), isTrue);
    for (final s in ['91,30', '-85,-181', 'NaN,10', '10,90,10']) {
      expect(validCoordinates(s), isFalse);
    }
  });
  test('高祖、玄孙与随机谱系往返', () {
    final random = Random(407);
    final b = Book('测试');
    final p = b.add('祖', '')..info['gender'] = '男';
    var last = p;
    for (int i = 0; i < 4; i++) {
      last = b.add('$i', '', last, 1)..info['gender'] = '男';
    }
    final k = Kin(b);
    expect(k.label(k.path(last, p)), '高祖父');
    expect(k.label(k.path(p, last)), '玄孙');
    for (int i = 0; i < 500; i++) {
      b.add('成员$i', '', b.people[random.nextInt(b.people.length)], 1);
    }
    final copy = cloneBook(b);
    expect(copy.links, b.links);
    expect(Kin(copy).walk(copy.people.first, Kin(copy).down).length, 505);
  });
  testWidgets('小地图与搜索关系路径', (t) async {
    final b = Book('族谱');
    final p = b.add('甲', '');
    b.add('乙', '', p, 1);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Tree(b, p, (_) {}))));
    await t.tap(find.byTooltip('小地图'));
    await t.pumpAndSettle();
    expect(
        t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .where((x) => x.painter is MiniMap),
        hasLength(1));
    await t.tap(find.byTooltip('查找与路径'));
    await t.pumpAndSettle();
    await t.tap(find.text('看路径').last);
    await t.pumpAndSettle();
    expect(find.textContaining('甲 → 乙'), findsOneWidget);
    await t.tap(find.byTooltip('退出路径'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
  testWidgets('工作台按缺失类型定位成员', (t) async {
    final b = Book('家谱');
    b.add('叶', '');
    await t.pumpWidget(App(Library()..books.add(b), (s) async {}));
    await t.pumpAndSettle();
    final f = find.text('待补资料与异常关系');
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
    await t.tap(find.text('出生日期'));
    await t.pumpAndSettle();
    expect(find.text('出生日期待补充'), findsOneWidget);
  });
}
