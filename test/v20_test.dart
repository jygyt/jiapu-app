import 'dart:io';
import 'dart:ffi';
import 'package:sqlite3/open.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/kin.dart';
import 'package:jiapu/layout.dart';
import 'package:jiapu/records.dart';
import 'package:jiapu/vault.dart';
import 'package:jiapu/importer.dart';
import 'package:jiapu/storage.dart';
import 'package:jiapu/publish.dart';

void main() {
  test('加密备份与错误密码', () async {
    final bytes = await protect('离线家谱', 'abcdefghij');
    expect(await unlock(bytes, 'abcdefghij'), '离线家谱');
    await expectLater(unlock(bytes, 'incorrect!'), throwsA(anything));
  }, timeout: const Timeout(Duration(minutes: 3)));
  test('世代及关系恢复', () {
    final b = Book('谱');
    final p = b.add('父', '');
    final c = b.add('子', '', p, 1);
    b.remove(p);
    b.meta['offset'] = '0';
    b.add('甲', '', c, -1);
    b.add('乙', '', c, -1);
    expect(b.restore(p), 1);
    expect(b.generation(p), 1);
    expect(cloneBook(b).meta.keys.any((k) => k.startsWith('pending:')), true);
  });
  test('合并状态和共同家长', () {
    final b = Book('谱');
    final p = b.add('甲', '')..info = {'state': '在世'};
    final other = cloneBook(b);
    other.people.first.info = {'state': '已故', 'death': '1999', 'grave': '墓'};
    expect(
        MergePlan(b, other).build({}, []).people.first.info, {'state': '在世'});
    final x = b.add('乙', '', p, 1);
    final y = b.add('丙', '', x, -1);
    final z = b.add('丁', '', y, 1);
    final kin = Kin(b);
    expect(kin.label(kin.path(p, z)), '经共同家长关联');
  });
  test('xlsx往返与同谱合并', () {
    final b = Book('谱');
    final a = b.add('父', '');
    b.add('子', '', a, 1);
    final x = spreadsheet(Publication(b, hide: false).excel());
    expect(x.links.length, 1);
    final c = b.add('甲', '');
    expect(consolidate(b, a, c).people.length, 2);
    expect(b.people.length, 3);
  });
  test('照片文件去重及历史恢复', () async {
    if (Platform.isWindows)
      open.overrideFor(
          OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/a.db';
    var store = await LocalStore.open(path);
    final l = await store.load();
    final b = Book('谱');
    l.books.add(b);
    final a = b.add('甲', '')..info = {'avatar': 'YQ=='};
    await store.save(l.encode());
    a.name = '乙';
    await store.save(l.encode());
    await store.db.close();
    store = await LocalStore.open(path);
    expect((await store.load()).encode(), l.encode());
    expect(
        (await store.snapshot((await store.history()).first))
            .books
            .first
            .people
            .first
            .info['avatar'],
        'YQ==');
    expect(Directory('$path.media').listSync().length, 1);
    await store.db.close();
    dir.deleteSync(recursive: true);
  });
  test('万人布局', () {
    final b = Book('大谱');
    final root = b.add('根', '');
    for (int i = 1; i < 10000; i++) {
      b.add('成员$i', '', root, 1);
    }
    final watch = Stopwatch()..start();
    final layout = Pedigree(b, {});
    expect(layout.points.length, 10000);
    print('10000人布局 ${watch.elapsedMilliseconds}ms');
  });
}
