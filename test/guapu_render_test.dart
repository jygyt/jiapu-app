import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/guapu.dart';
import 'package:jiapu/guapu_codec.dart';
import 'package:jiapu/storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

Future<ui.Image> _decodeImage(Uint8List bytes) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromList(bytes, c.complete);
  return c.future;
}

Book _buildBook() {
  final b = Book('劉氏族譜')
    ..meta = {
      'offset': '3',
      'start': '1',
      'words': '嗣祥成庆永 镇泽林焕培\n宽厚传家远 惟德昭世昌',
      'origins': '刘氏宗族于明成帝永乐二年由山西洪洞县迁徙而来。',
    };
  final r = b.add('刘成礼', '')..info = {'state': '已故', 'gender': '男'};
  final c1 = b.add('刘庆范', '', r, 1)..info = {'state': '已故', 'gender': '男'};
  final c2 = b.add('刘庆元', '', r, 1)..info = {'state': '在世', 'gender': '男'};
  b.add('王氏', '', c2, 0)..info = {'state': '在世', 'gender': '女'};
  b.add('刘磊', '北京定居 后代不详', c1, 1)..info = {'state': '已故', 'gender': '男'};
  return b;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('完整版挂谱 PNG 渲染有效图像并支持无损导回', () async {
    final b = _buildBook();
    final backupJson = (Library()..books.add(prepareGuapuPayloadBook(b))).backup();
    final renderer = GuapuRenderer(
      b,
      options: const GuapuOptions(hide: false, showSpouses: true),
    );
    final pngBytes = await renderer.renderPng(backupJson: backupJson);

    final img = await _decodeImage(pngBytes);
    expect(img.width, greaterThan(400));
    expect(img.height, greaterThan(200));
    img.dispose();

    final decoded = GuapuCodec.decode(pngBytes);
    expect(decoded.sourceFormat, 'png');
    expect(decoded.options['showSpouses'], true);
    expect(decoded.library.books.single.title, '劉氏族譜');
    expect(decoded.library.books.single.people.length, b.people.length);
    expect(decoded.library.books.single.links.length, b.links.length);
  });

  test('完整版挂谱 PDF 渲染有效单页文档并支持无损导回', () async {
    final b = _buildBook();
    final backupJson = (Library()..books.add(prepareGuapuPayloadBook(b))).backup();
    final renderer = GuapuRenderer(b, options: const GuapuOptions(hide: false));
    final pdfBytes = await renderer.renderPdf(backupJson: backupJson);

    expect(GuapuCodec.isPdf(pdfBytes), true);
    final decoded = GuapuCodec.decode(pdfBytes);
    expect(decoded.sourceFormat, 'pdf');
    expect(decoded.library.books.single.title, '劉氏族譜');
    expect(decoded.library.books.single.people.length, b.people.length);
    expect(
      decoded.library.books.single.people
          .firstWhere((p) => p.name == '刘磊')
          .note,
      '北京定居 后代不详',
    );
  });

  test('隐私版挂谱 PNG 与 PDF 严禁内嵌任何可导入数据（即便调用方误传 backupJson）', () async {
    final b = _buildBook();
    final accidentalBackup = (Library()..books.add(b)).backup();
    final renderer = GuapuRenderer(b, options: const GuapuOptions(hide: true));

    final pngBytes = await renderer.renderPng(backupJson: accidentalBackup);
    final img = await _decodeImage(pngBytes);
    expect(img.width, greaterThan(200));
    img.dispose();
    expect(
      () => GuapuCodec.decode(pngBytes),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );

    final pdfBytes = await renderer.renderPdf(backupJson: accidentalBackup);
    expect(GuapuCodec.isPdf(pdfBytes), true);
    expect(
      () => GuapuCodec.decode(pdfBytes),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );
  });

  test('空族谱渲染挂谱抛出明确提示', () {
    expect(() => GuapuRenderer(Book('空谱')), throwsA(isA<FormatException>()));
  });

  test('LocalStore 懒加载头像通过 exportBackup 嵌入挂谱 PDF 后可完整无损还原', () async {
    if (Platform.isWindows) {
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    }
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = Directory.systemTemp.createTempSync();
    final dbPath = '${dir.path}/guapu.db';
    final avatarB64 = base64Encode([1, 2, 3, 4, 5, 6, 7, 8]);
    final store = await LocalStore.open(dbPath);
    try {
      final lib = await store.load();
      final b = _buildBook();
      b.people.first.info['avatar'] = avatarB64;
      lib.books.add(b);
      await store.save(lib.encode());

      // Load with lazyMedia=true so avatar is now a `media:<sha256>` ref.
      final lazyLib = await store.load(lazyMedia: true);
      final lazyBook = lazyLib.books.single;
      expect(isMediaRef(lazyBook.people.first.info['avatar']), true);

      final sanitized = prepareGuapuPayloadBook(lazyBook);
      final backupJson =
          await store.exportBackup(Library()..books.add(sanitized));
      final pdfBytes = await GuapuRenderer(
        lazyBook,
        options: const GuapuOptions(hide: false),
      ).renderPdf(backupJson: backupJson);

      final decoded = GuapuCodec.decode(pdfBytes);
      expect(
        decoded.library.books.single.people.first.info['avatar'],
        avatarB64,
      );
    } finally {
      await store.db.close();
      dir.deleteSync(recursive: true);
    }
  });
}
