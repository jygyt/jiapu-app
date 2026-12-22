import 'package:jiapu/profile.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ffi';
import 'package:sqlite3/open.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/records.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/storage.dart';
import 'package:jiapu/publish.dart';

void main() {
  test('农历正月和闰月换算、历史文字保留', () {
    expect(lunarHint('2024-01-01'), contains('2024-02-10'));
    expect(lunarHint('2023-闰2-01'), contains('2023-03-22'));
    expect(lunarHint('光绪二年'), isEmpty);
  });
  test('真实世代、字辈、房支、日期和重名检查', () {
    final b = Book('族谱')
      ..meta = {'offset': '11', 'start': '11', 'words': '世 德 志'};
    final x = b.add('陈明', '')..info = {'birth': '1960', 'branch': '长房'};
    final y = b.add('陈明', '', x, 1)..info = {'birth': '1930'};
    expect(b.generation(y), 12);
    expect(b.suggest(x, 1), {'word': '德', 'branch': '长房'});
    expect(issues(b).any((e) => e.$2.contains('晚于')), true);
    expect(issues(b).where((e) => e.$2.contains('同名')).length, 2);
    expect(
        parseRows(prepareScan('1. 陈明 男 1980年生\n李梅，女，2000-02-29'))
            .first['birth'],
        '1980');
    expect(() => parseRows('甲，男，1900-02-29'), throwsFormatException);
  });
  test('合并副本按编号增量新增，不覆写原档、不过度重名合并', () {
    final b = Book('谱');
    final a = b.add('张甲', '本地');
    b.setSelf(a);
    final other = cloneBook(b);
    other.people.first.note = '来稿';
    final child = other.add('张甲', '', other.people.first, 1);
    other.setSelf(child);
    final plan = MergePlan(b, other);
    expect(plan.conflicts, ['${a.id}:note']);
    final result = plan.build(plan.conflicts.toSet(), []);
    expect(result.people.length, 2);
    expect(result.links.length, 1);
    expect(result.people.first.note, '来稿');
    expect(a.note, '本地');
    expect(result.me!.id, a.id);
    expect(result.people.last.info.containsKey('isSelf'), false);
    expect(MergePlan(result, other).fresh, isEmpty);
  });
  test('分段相册和最近八次历史可在重启后加载', () async {
    if (Platform.isWindows)
      open.overrideFor(
          OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/14.db';
    var store = await LocalStore.open(path);
    final l = await store.load();
    final b = Book('原谱');
    l.books.add(b);
    b.add('甲', '');
    for (int i = 0; i < 10; i++) {
      b.title = '版本$i';
      await store.save(l.encode());
    }
    b.meta['album'] = '𠮷' * 140000;
    await store.save(l.encode());
    await store.db.close();
    store = await LocalStore.open(path);
    expect((await store.load()).books.single.meta['album'], b.meta['album']);
    final versions = await store.history();
    expect(versions.length, 8);
    expect((await store.snapshot(versions.first)).books.single.title, '版本9');
    expect((await store.snapshot(versions.last)).books.single.title, '版本2');
    await store.db.close();
    dir.deleteSync(recursive: true);
  });
  testWidgets('导出工作簿和两类 PDF、PNG 字节有效', (t) async {
    final b = Book('陈氏');
    final a = b.add('陈甲', '')..info = {'state': '已故', 'bio': '甲 & 乙 < 史料'};
    b.add('保密姓名', '', a, 1);
    final pub = Publication(b);
    final files = ZipDecoder().decodeBytes(pub.excel(), verify: true);
    for (final file in files.files) {
      XmlDocument.parse(utf8.decode(file.content));
    }
    final sheet =
        utf8.decode(files.findFile('xl/worksheets/sheet1.xml')!.content);
    expect(sheet, contains('陈甲'));
    expect(sheet, isNot(contains('保密姓名')));
    await t.runAsync(() async {
      final png = await pub.png();
      expect(png.take(4), [137, 80, 78, 71]);
      for (final v in [true, false]) {
        final bytes = await pub.document(v);
        expect(ascii.decode(bytes.take(4).toList()), '%PDF');
      }
    });
    expect(t.takeException(), isNull);
  });
  testWidgets('家庭批量录入和检查流程', (t) async {
    final l = Library();
    l.books.add(Book('谱'));
    await t.pumpWidget(App(l, (s) async {}));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final f = find.text(label).last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap('更多');
    await tap('家庭与批量录入');
    await tap('新建家庭');
    final fields = find.byType(TextFormField);
    await t.enterText(fields.at(1), '父');
    await t.enterText(fields.at(2), '母');
    await t.enterText(fields.last, '甲，男，1980\n乙，女，1985');
    await tap('预览');
    await tap('确认');
    expect(l.books.single.people.length, 4);
    expect(l.books.single.links.length, 5);
    await tap('更多');
    await tap('族谱检查');
    expect(find.text('出生日期待补充'), findsWidgets);
  });
}
