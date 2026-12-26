import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/media_ui.dart';
import 'package:jiapu/profile.dart';
import 'package:jiapu/records.dart';
import 'package:jiapu/storage.dart';
import 'package:jiapu/vault.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

// 1x1 transparent PNG
const _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
const _otherBytesBase64 = 'YWJjZA==';

void main() {
  setUpAll(() {
    if (Platform.isWindows) {
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    }
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  test('懒加载保持 media 引用不展开 Base64，增量保存与导出备份均正常', () async {
    final dir = Directory.systemTemp.createTempSync();
    final path = '${dir.path}/lazy.db';
    var store = await LocalStore.open(path);
    try {
      final lib = await store.load(lazyMedia: true);
      final b = Book('谱');
      lib.books.add(b);
      final p = b.add('陈明', '')..info = {'avatar': _pngBase64};
      b.meta['archive:家族相册'] = jsonEncode([
        {'title': '合影', 'image': _pngBase64}
      ]);
      await store.save(lib.encode());
      await store.media.externalizeLibrary(lib);

      expect(isMediaRef(p.info['avatar']), true);
      final albumItems = records(b, 'archive:家族相册');
      expect(isMediaRef(albumItems.single['image']), true);

      // Reopen in lazy mode: memory keeps media:<sha256> refs
      await store.db.close();
      store = await LocalStore.open(path);
      final lazyLib = await store.load(lazyMedia: true);
      final lazyAvatar = lazyLib.books.single.people.single.info['avatar']!;
      expect(isMediaRef(lazyAvatar), true);

      // Untrusted external Library.parse rejects raw media refs by default
      expect(() => Library.parse(lazyLib.encode()), throwsFormatException);

      // Saving a lazy library with a second person's new Base64 avatar preserves existing refs
      final q = lazyLib.books.single.add('陈芳', '')
        ..info = {'avatar': _otherBytesBase64};
      await store.save(lazyLib.encode());
      await store.media.externalizeLibrary(lazyLib);
      expect(isMediaRef(q.info['avatar']), true);

      // Portable backup expands all media refs back to real Base64 with sha256 checksum
      final backupJson = await store.exportBackup(lazyLib);
      expect(backupJson, isNot(contains('media:')));
      final restored = Library.parse(backupJson);
      expect(restored.books.single.people.first.info['avatar'], _pngBase64);
      expect(
        restored.books.single.people.last.info['avatar'],
        _otherBytesBase64,
      );
      expect(
        records(restored.books.single, 'archive:家族相册').single['image'],
        _pngBase64,
      );
    } finally {
      if (store.db.isOpen) await store.db.close();
      dir.deleteSync(recursive: true);
    }
  });

  test('MergePlan 与 cloneBook 兼容 media 引用且相同照片不误报冲突', () {
    final base = Book('谱');
    final p = base.add('甲', '')
      ..info = {'avatar': mediaSignature(_pngBase64)};
    final sameRemote = Book('来稿');
    sameRemote.people.add(
      Person('甲', 0, key: p.id)..info = {'avatar': _pngBase64},
    );
    expect(MergePlan(base, sameRemote).conflicts, isEmpty);

    final diffRemote = Book('来稿2');
    diffRemote.people.add(
      Person('甲', 0, key: p.id)..info = {'avatar': _otherBytesBase64},
    );
    expect(MergePlan(base, diffRemote).conflicts, ['${p.id}:avatar']);

    final cloned = cloneBook(base);
    expect(cloned.people.single.info['avatar'], p.info['avatar']);
  });

  testWidgets('MediaScope 下 portrait 通过 FileImage 懒加载 media 引用', (t) async {
    final dir = Directory.systemTemp.createTempSync();
    try {
      final media = MediaFiles(dir.path);
      final ref = (await t.runAsync(() => media.externalizeValue(_pngBase64)))!;
      expect(isMediaRef(ref), true);

      await t.pumpWidget(
        MaterialApp(
          home: MediaScope(
            media: media,
            child: Scaffold(body: portrait('陈明', ref, 24)),
          ),
        ),
      );
      final avatar = t.widget<CircleAvatar>(find.byType(CircleAvatar));
      expect(avatar.foregroundImage, isA<FileImage>());
      expect(t.takeException(), isNull);
    } finally {
      PaintingBinding.instance.imageCache.clear();
      dir.deleteSync(recursive: true);
    }
  });
}
