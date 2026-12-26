import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/calendar.dart';

import 'dart:io';
import 'dart:ffi';
import 'package:sqlite3/open.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flutter/material.dart';
import 'package:jiapu/insights.dart';
import 'package:jiapu/importer.dart';
import 'package:jiapu/storage.dart';
import 'package:jiapu/publish.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/profile.dart';

import 'package:jiapu/vault.dart';

void main() {
  test('个人相册文件有历史引用时不可清理，清理前重复检查', () async {
    final dir = Directory.systemTemp.createTempSync();
    final files = MediaFiles(dir.path);
    final b = Book('谱');
    final p = b.add('甲', '');
    final lib = Library()..books.add(b);
    final empty = lib.encode();
    b.meta['archive:个人相册:${p.id}'] = '[{"title":"老照片","image":"YWJj"}]';
    final raw = await files.transform(lib.encode(), false);
    expect(raw, contains('media:'));
    final photo = dir.listSync().single as File;
    await photo
        .setLastModified(DateTime.now().subtract(const Duration(days: 10)));
    final report = await files.inspect(Stream.value(empty));
    expect(report.unused.length, 1);
    expect(
        await files.clean(Stream.fromIterable([empty, raw]), report.unused), 0);
    expect(await files.transform(raw, true), lib.encode());
    expect(await files.clean(Stream.value(empty), report.unused), 1);
    expect((await files.inspect(Stream.value(raw))).missing, 1);
    dir.deleteSync(recursive: true);
  });

  test('资料齐全口径与精确寿命', () {
    final b = Book('家谱');
    final p = b.add('甲', '')
      ..info = {
        'birth': '1901-02-01',
        'death': '1981-01-01',
        'state': '已故',
        'gender': '女'
      };
    b.add('乙', '', p, 1)
      ..info = {'birth': '1930', 'death': '2024', 'state': '已故'};
    final s = FamilyStats(b, DateTime(2026));
    expect(s.lifetimes, [79]);
    expect(s.percent, 50);
    expect(narrative(b, p), contains('记载子女1人'));
    expect(narrative(b, p), isNot(contains('配偶')));
  });
  test('去重保留相册和行传，隐私版不含行传', () {
    final b = Book('家谱');
    final a = b.add('甲', ''), c = b.add('甲', '');
    b.meta['行传:${c.id}'] = '私人稿';
    b.meta['archive:个人相册:${c.id}'] = '[{"title":"老照片"}]';
    final result = consolidate(b, a, c);
    expect(result.meta['archive:个人相册:${a.id}'], contains('老照片'));
    expect(Publication(result).manuscript(a), isEmpty);
    expect(Publication(result, hide: false).manuscript(a), '私人稿');
  });
  test('撤销新增后数据库重开没有孤立行，重做恢复头像', () async {
    if (Platform.isWindows)
      open.overrideFor(
          OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/db';
    var store = await LocalStore.open(path);
    final l = await store.load();
    final b = Book('谱');
    l.books.add(b);
    final a = b.add('甲', '');
    await store.save(l.encode());
    final old = store.previous!;
    b.add('乙', '', a, 1)..info['avatar'] = 'YWJj';
    await store.save(l.encode());
    final updated = store.previous!;
    await store.save((await store.expand(old)).encode());
    await store.db.close();
    store = await LocalStore.open(path);
    expect((await store.load()).books.single.people.length, 1);
    expect(await store.db.query('avatar'), isEmpty);
    await store.save((await store.expand(updated)).encode());
    expect(
        (await store.load()).books.single.people.last.info['avatar'], 'YWJj');
    await store.db.close();
    dir.deleteSync(recursive: true);
  });
  testWidgets('快速输入仅合并写入一次草稿', (t) async {
    int n = 0;
    await t.pumpWidget(
        MaterialApp(home: ProfileEditor('编辑', null, onDraft: (v) => n++)));
    for (final s in ['陈', '陈一', '陈一明']) {
      await t.enterText(find.byKey(const ValueKey('name')), s);
      await t.pump(const Duration(milliseconds: 80));
    }
    expect(n, 0);
    await t.pump(const Duration(milliseconds: 500));
    expect(n, 1);
  });
  testWidgets('应用内帮助可搜索并展示内嵌系统截图', (t) async {
    await t.pumpWidget(App(Library(), (s) async {}));
    await t.pumpAndSettle();
    await t.tap(find.byType(PopupMenuButton<String>));
    await t.pumpAndSettle();
    await t.tap(find.text('使用帮助'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await t.enterText(find.byType(TextField), '换机');
    await t.pumpAndSettle();
    expect(find.text('备份换机与恢复'), findsOneWidget);
    await t.enterText(find.byType(TextField), '阳历日历选择');
    await t.pumpAndSettle();
    final imageCard = find
        .ancestor(
          of: find.byType(Image).first,
          matching: find.byType(InkWell),
        )
        .first;
    await t.ensureVisible(imageCard);
    await t.pumpAndSettle();
    await t.tap(imageCard);
    await t.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('单步撤销重做', (t) async {
    final l = Library()..books.add(Book('谱'));
    await t.pumpWidget(App(l, (s) async {}));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    await tap('添加第一位成员');
    await t.enterText(find.byKey(const ValueKey('name')), '陈甲');
    await tap('保存');
    for (final label in ['撤销上次修改', '重做上次修改']) {
      await t.tap(find.byType(PopupMenuButton<String>));
      await t.pumpAndSettle();
      await tap(label);
      await tap('确认');
      expect(l.books.single.people.length, label.startsWith('撤销') ? 0 : 1);
    }
  });

  test('错误农历回退公历，正确农历不重复提醒', () {
    final b = Book('谱');
    final p = b.add('陈', '')
      ..info = {
        'state': '在世',
        'birth': '1980-01-03',
        'lunarBirth': '1980-13-01'
      };
    expect(
        events(b, DateTime(2025, 1, 1)).single.day, DateTime.utc(2025, 1, 3));
    p.info['lunarBirth'] = '1980-06-01';
    expect(events(b, DateTime(2025, 1, 1)), isEmpty);
  });
  test('改名同步关联，解除婚姻清除双向状态', () {
    final b = Book('谱');
    final p = b.add('旧名', '');
    final q = b.add('乙', '', p, 0);
    q.info['婚姻 · ${p.id}'] = '旧名 · 离异 · 旧名';
    p.info['marriage:${q.id}'] = '离异';
    b.rename(p, '新名');
    expect(q.info.values.single, '新名 · 离异 · 旧名');
    b.unlink(b.links.single);
    expect(q.info, isEmpty);
    expect(p.info, isEmpty);
    expect(b.links, isEmpty);
  });
}
