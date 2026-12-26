import 'vault.dart';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'book.dart';

import 'package:collection/collection.dart';

class LocalStore {
  final Database db;
  LocalStore(this.db);
  String? previous;
  MediaFiles get media => MediaFiles('${db.path}.media');
  static Future<LocalStore> open([String path = 'jiapu.db']) async {
    final db = await openDatabase(
      path,
      version: 3,
      onOpen: extra,
      onCreate: (tx, _) => schema(tx),
      onUpgrade: (tx, old, next) async {
        if (old == 2) {
          await tx.execute(
            "ALTER TABLE genealogy ADD COLUMN meta TEXT NOT NULL DEFAULT '{}'",
          );
          return;
        }
        final rows = await tx.query('library', orderBy: 'id');
        final oldData = rows.isEmpty
            ? Library()
            : Library.parse(rows.map((r) => r['body'] as String).join());
        await schema(tx);
        await write(tx, oldData.encode(), null);
        final migrated = await read(tx);
        if (!const DeepCollectionEquality().equals(
          jsonDecode(migrated.encode()),
          jsonDecode(oldData.encode()),
        )) throw StateError('迁移校验失败');
        await tx.execute('DROP TABLE library');
      },
    );
    return LocalStore(db);
  }

  static Future<void> schema(DatabaseExecutor tx) async {
    await extra(tx);
    await tx.execute(
      'CREATE TABLE genealogy(id INTEGER PRIMARY KEY,title TEXT NOT NULL,meta TEXT NOT NULL)',
    );
    await tx.execute(
      'CREATE TABLE person(book INTEGER,id TEXT,position INTEGER,name TEXT,level INTEGER,note TEXT,info TEXT,deleted INTEGER,PRIMARY KEY(book,id))',
    );
    await tx.execute(
      'CREATE TABLE relation(book INTEGER,position INTEGER,src TEXT,dst TEXT,kind INTEGER,PRIMARY KEY(book,position))',
    );
    await tx.execute(
      'CREATE TABLE avatar(book INTEGER,id TEXT,data TEXT,PRIMARY KEY(book,id))',
    );
  }

  static Future<Library> read(DatabaseExecutor tx,
      {MediaFiles? files,
      void Function(String)? capture,
      bool allowMediaRefs = false}) async {
    final books = <Map<String, dynamic>>[];
    for (final g in await tx.query('genealogy', orderBy: 'id')) {
      final args = [g['id']];
      final people = <Map<String, dynamic>>[],
          trash = <String>[],
          links = <List>[];
      final images = {
        for (final r in await tx.query(
          'avatar',
          where: 'book=?',
          whereArgs: args,
        ))
          r['id']: r['data'],
      };
      for (final r in await tx.query(
        'person',
        where: 'book=?',
        whereArgs: args,
        orderBy: 'position',
      )) {
        final info = jsonDecode(r['info'] as String);
        if (images.containsKey(r['id'])) info['avatar'] = images[r['id']];
        people.add({
          'name': r['name'],
          'level': r['level'],
          'note': r['note'],
          'id': r['id'],
          'info': info,
        });
        if (r['deleted'] == 1) trash.add(r['id'] as String);
      }
      for (final r in await tx.query(
        'relation',
        where: 'book=?',
        whereArgs: args,
        orderBy: 'position',
      )) {
        links.add([r['src'], r['dst'], r['kind']]);
      }
      books.add({
        'title': g['title'],
        'meta': jsonDecode(g['meta'] == ''
            ? (await tx.query('supplement',
                    where: 'book=?', whereArgs: args, orderBy: 'part'))
                .map((r) => r['body'] as String)
                .join()
            : g['meta'] as String),
        'people': people,
        'trash': trash,
        'links': links,
      });
    }
    final raw = jsonEncode({'version': 3, 'books': books});
    capture?.call(raw);
    return Library.parse(
        files == null ? raw : await files.transform(raw, true),
        allowMediaRefs: allowMediaRefs);
  }

  Future<Library> expand(String raw, {bool lazyMedia = false}) async =>
      lazyMedia
          ? Library.parse(raw, allowMediaRefs: true)
          : Library.parse(await media.transform(raw, true));

  Future<Library> load({bool lazyMedia = false}) async {
    final lib = await read(
      db,
      capture: (s) => previous = s,
      files: lazyMedia ? null : media,
      allowMediaRefs: lazyMedia,
    );
    previous ??= lib.encode();
    return lib;
  }

  Future<String> exportEncoded(Library library) =>
      media.transform(library.encode(), true);

  Future<String> exportBackup(Library library) async =>
      Library.attachChecksum(await exportEncoded(library));

  Future<List<Map<String, Object?>>> logs() =>
      db.query('operation', orderBy: 'id DESC', limit: 100);
  Future<Map<String, String>?> draft(String key) async {
    final rows = await db.query('draft', where: 'id=?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return Map<String, String>.from(jsonDecode(rows.single['body'] as String));
  }

  Future<void> saveDraft(String key, Map<String, String>? data) async {
    if (data == null) {
      await db.delete('draft', where: 'id=?', whereArgs: [key]);
      return;
    }
    await db.insert('draft', {'id': key, 'body': jsonEncode(data)},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> getPref(String key) async {
    final rows = await db.query('app_pref', where: 'key=?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return rows.single['value'] as String;
  }

  Future<void> setPref(String key, String? value) async {
    if (value == null) {
      await db.delete('app_pref', where: 'key=?', whereArgs: [key]);
      return;
    }
    await db.insert('app_pref', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> extra(DatabaseExecutor tx) async {
    await tx.execute(
        'CREATE TABLE IF NOT EXISTS draft(id TEXT PRIMARY KEY,body TEXT NOT NULL)');
    await tx.execute(
        'CREATE TABLE IF NOT EXISTS operation(id INTEGER PRIMARY KEY,stamp INTEGER,summary TEXT)');
    await tx.execute(
        'CREATE TABLE IF NOT EXISTS revision(stamp INTEGER, part INTEGER,body TEXT,PRIMARY KEY(stamp,part))');
    await tx.execute(
        'CREATE TABLE IF NOT EXISTS supplement(book INTEGER,part INTEGER,body TEXT,PRIMARY KEY(book,part))');
    await tx.execute(
        'CREATE TABLE IF NOT EXISTS app_pref(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
  }

  Future<List<int>> history() async => [
        for (final row in await db.rawQuery(
            'SELECT DISTINCT stamp FROM revision ORDER BY stamp DESC'))
          row['stamp'] as int
      ];
  Stream<String> photoSources(String? undo) async* {
    if (previous == null || !db.isOpen) throw const FormatException('尚未加载族谱');
    yield previous!;
    if (undo != null) yield undo;
    for (final stamp in await history()) {
      final rows = await db.query('revision',
          where: 'stamp=?', whereArgs: [stamp], orderBy: 'part');
      yield rows.map((x) => x['body'] as String).join();
    }
  }

  Future<Library> snapshot(int stamp, {bool lazyMedia = false}) async {
    final rows = await db.query('revision',
        where: 'stamp=?', whereArgs: [stamp], orderBy: 'part');
    final raw = rows.map((r) => r['body'] as String).join();
    return lazyMedia
        ? Library.parse(raw, allowMediaRefs: true)
        : Library.parse(await media.transform(raw, true));
  }

  Future<void> save(String full, {DateTime? clock}) async {
    final data = await media.transform(full, false);
    await db.transaction((tx) async {
      final old = previous;
      if (old != null && old != data && jsonDecode(old)['books'].isNotEmpty) {
        final stamp = (clock ?? DateTime.now()).microsecondsSinceEpoch;
        final batch = tx.batch();
        for (int i = 0; i < old.length;) {
          final end = chunkEnd(old, i);
          batch.insert('revision',
              {'stamp': stamp, 'part': i, 'body': old.substring(i, end)});
          i = end;
        }
        final stamps = [
          stamp,
          for (final row in await tx.rawQuery(
              'SELECT DISTINCT stamp FROM revision ORDER BY stamp DESC'))
            row['stamp'] as int
        ];
        final days = <(int, int, int)>{};
        for (final (i, id) in stamps.indexed) {
          final d = DateTime.fromMicrosecondsSinceEpoch(id);
          final daily = days.length < 7 && days.add((d.year, d.month, d.day));
          if (i >= 8 && !daily)
            batch.delete('revision', where: 'stamp=?', whereArgs: [id]);
        }
        await batch.commit(noResult: true);
      }
      await write(tx, data, old);
      final current = jsonDecode(data)['books'] as List;
      final prior = old == null ? [] : jsonDecode(old)['books'] as List;
      for (final (i, b) in current.indexed) {
        final was = i < prior.length ? prior[i] : null;
        if (was != null && jsonEncode(was) == jsonEncode(b)) continue;
        final summary = was == null
            ? '新增族谱'
            : jsonEncode(was['trash']) != jsonEncode(b['trash'])
                ? '回收站变更'
                : was['people'].length != b['people'].length
                    ? '新增成员'
                    : jsonEncode(was['links']) != jsonEncode(b['links'])
                        ? '调整关系'
                        : jsonEncode(was['meta']) != jsonEncode(b['meta'])
                            ? '修改族谱资料'
                            : '编辑人物';
        await tx.insert('operation', {
          'stamp': DateTime.now().millisecondsSinceEpoch,
          'summary': '${b["title"]} · $summary'
        });
      }
      await tx.execute(
          'DELETE FROM operation WHERE id NOT IN (SELECT id FROM operation ORDER BY id DESC LIMIT 100)');
    });
    previous = data;
  }

  // Books are append-only. Person IDs are scoped to a book, including imported copies.
  static Future<void> write(
    DatabaseExecutor tx,
    String data,
    String? last,
  ) async {
    final books = jsonDecode(data)['books'] as List;
    final old = last == null ? [] : jsonDecode(last)['books'] as List;
    final batch = tx.batch();
    for (final (i, b) in books.indexed) {
      final before = i < old.length ? old[i] : null;
      final meta = jsonEncode(b['meta']);
      if (before == null ||
          before['title'] != b['title'] ||
          jsonEncode(before['meta']) != meta) {
        final split = meta.length > 131072;
        batch.insert('genealogy',
            {'id': i, 'title': b['title'], 'meta': split ? '' : meta},
            conflictAlgorithm: ConflictAlgorithm.replace);
        batch.delete('supplement', where: 'book=?', whereArgs: [i]);
        if (split) {
          for (int pos = 0; pos < meta.length;) {
            final end = chunkEnd(meta, pos);
            batch.insert('supplement',
                {'book': i, 'part': pos, 'body': meta.substring(pos, end)});
            pos = end;
          }
        }
      }
      final deleted = Set.from(b['trash']);
      final prior = Set.from(before?['trash'] ?? []);
      final rows = b['people'] as List;
      if (before != null && rows.length < before['people'].length) {
        final remaining = {for (final p in rows) p['id']};
        for (final p in before['people']) {
          if (remaining.contains(p['id'])) continue;
          for (final table in ['person', 'avatar']) {
            batch.delete(table,
                where: 'book=? AND id=?', whereArgs: [i, p['id']]);
          }
        }
      }
      for (final (j, p) in rows.indexed) {
        final id = p['id'];
        final prev = before != null && j < before['people'].length
            ? before['people'][j]
            : null;
        if (prev != null &&
            deleted.contains(id) == prior.contains(id) &&
            jsonEncode(prev) == jsonEncode(p)) continue;
        final info = Map<String, dynamic>.from(p['info']);
        final photo = info.remove('avatar');
        batch.insert(
            'person',
            {
              'book': i,
              'id': id,
              'position': j,
              'name': p['name'],
              'level': p['level'],
              'note': p['note'],
              'info': jsonEncode(info),
              'deleted': deleted.contains(id) ? 1 : 0,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
        if (photo != null) {
          batch.insert(
              'avatar',
              {
                'book': i,
                'id': id,
                'data': photo,
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
        } else {
          batch.delete('avatar', where: 'book=? AND id=?', whereArgs: [i, id]);
        }
      }
      if (jsonEncode(before?['links']) != jsonEncode(b['links'])) {
        batch.delete('relation', where: 'book=?', whereArgs: [i]);
        for (final (j, e) in (b['links'] as List).indexed) {
          batch.insert('relation', {
            'book': i,
            'position': j,
            'src': e[0],
            'dst': e[1],
            'kind': e[2],
          });
        }
      }
    }
    await batch.commit(noResult: true);
  }
}
