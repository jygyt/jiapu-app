import 'dart:io';
import 'dart:ffi';

import 'package:sqlite3/open.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('v0.4 分表升级保留人物，改名及封面资料重启后可读', () async {
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/legacy.db';
    final old = await openDatabase(
      path,
      version: 2,
      onCreate: (tx, _) async {
        await LocalStore.schema(tx);
        await tx.execute('DROP TABLE genealogy');
        await tx.execute(
          'CREATE TABLE genealogy(id INTEGER PRIMARY KEY,title TEXT NOT NULL)',
        );
        await tx.insert('genealogy', {'id': 0, 'title': '旧谱'});
        await tx.insert('person', {
          'book': 0,
          'id': 'abc',
          'position': 0,
          'name': '陈明',
          'level': 0,
          'note': '旧传记',
          'info': '{}',
          'deleted': 0,
        });
      },
    );
    await old.close();
    var store = await LocalStore.open(path);
    final lib = await store.load();
    final b = lib.books.single;
    expect(b.meta, isEmpty);
    expect(b.people.single.note, '旧传记');
    b.title = '新谱';
    b.meta = {'hall': '德星堂', 'words': '世德志宏昌', 'start': '2'};
    await store.save(lib.encode());
    await store.db.close();
    store = await LocalStore.open(path);
    expect((await store.load()).encode(), lib.encode());
    await store.db.close();
    dir.deleteSync(recursive: true);
  });
  setUpAll(() {
    if (Platform.isWindows)
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  test('旧库升级、关联、回收站、重启', () async {
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/test.db';
    final db = await openDatabase(
      path,
      version: 1,
      onCreate: (tx, _) =>
          tx.execute('CREATE TABLE library(id INTEGER PRIMARY KEY,body TEXT)'),
    );
    final old = Library();
    final b = Book('测试');
    old.books.add(b);
    final a = b.add('甲', '旧记录');
    a.info = {'avatar': 'YQ==', 'native': '长沙'};
    b.add('乙', '', a, 0);
    b.add('丙', '', a, 1);
    final s = old.encode().replaceFirst('"version":3', '"version":2');
    for (final chunk in [s.substring(0, 50), s.substring(50)]) {
      await db.insert('library', {'body': chunk});
    }
    await db.close();
    var store = await LocalStore.open(path);
    final lib = await store.load();
    final book = lib.books.single;
    expect(book.people.first.info, a.info);
    final child = book.people.last;
    book.connect(book.people[1], child, 1);
    expect(book.parents(child), 2);
    expect(() => book.connect(book.people[1], child, 1), throwsStateError);
    expect(() => book.connect(child, book.people[0], 1), throwsStateError);
    await store.save(lib.encode());
    book.remove(child);
    await store.save(lib.encode());
    await store.db.close();
    store = await LocalStore.open(path);
    final loaded = await store.load();
    final next = loaded.books.single;
    expect(next.trash.single.name, '丙');
    expect(next.restore(next.trash.single), 0);
    expect(next.parents(next.people.last), 2);
    await store.save(loaded.encode());
    expect((await store.load()).encode(), loaded.encode());
    await store.db.close();
    dir.deleteSync(recursive: true);
  });
  test('损坏旧库升级失败保留原记录', () async {
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/bad.db';
    var db = await openDatabase(
      path,
      version: 1,
      onCreate: (tx, _) =>
          tx.execute('CREATE TABLE library(id INTEGER PRIMARY KEY,body TEXT)'),
    );
    await db.insert('library', {'body': 'bad'});
    await db.close();
    await expectLater(LocalStore.open(path), throwsA(anything));
    db = await openDatabase(path);
    expect((await db.query('library')).single['body'], 'bad');
    expect(await db.getVersion(), 1);
    await db.close();
    dir.deleteSync(recursive: true);
  });
  test('家长名额冲突时不覆盖新关系', () {
    final b = Book('测试');
    final p = b.add('甲', '');
    final a = b.add('乙', '', p, -1);
    b.add('丙', '', p, -1);
    b.remove(a);
    b.add('丁', '', p, -1);
    expect(b.restore(a), 1);
    expect(b.parents(p), 2);
  });
  test('本机偏好表支持读写删除且不进入族谱备份', () async {
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/pref.db';
    var store = await LocalStore.open(path);
    try {
      expect(await store.getPref('update.channel'), isNull);
      await store.setPref('update.channel', 'beta');
      await store.setPref('update.autoCheck', '0');
      expect(await store.getPref('update.channel'), 'beta');
      expect(await store.getPref('update.autoCheck'), '0');
      await store.db.close();

      store = await LocalStore.open(path);
      final lib = await store.load();
      expect(await store.getPref('update.channel'), 'beta');
      expect(await store.getPref('update.autoCheck'), '0');
      expect(lib.encode(), isNot(contains('update.channel')));
      expect(lib.encode(), isNot(contains('update.autoCheck')));
      expect(lib.backup(), isNot(contains('update.channel')));
      expect(lib.backup(), isNot(contains('update.autoCheck')));

      await store.setPref('update.channel', null);
      expect(await store.getPref('update.channel'), isNull);
      expect(await store.getPref('update.autoCheck'), '0');
    } finally {
      if (store.db.isOpen) await store.db.close();
      dir.deleteSync(recursive: true);
    }
  });
}
