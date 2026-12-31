import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/guapu_codec.dart';
import 'package:pdf/widgets.dart' as pw;

// Minimal valid 1x1 transparent PNG.
final Uint8List _minimalPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

Book _sampleBook() {
  final b = Book('测试族谱')
    ..meta = {
      'offset': '3',
      'start': '1',
      'words': '嗣祥成庆永 镇泽林焕培',
      'origins': '明永乐二年迁徙而来',
      'branch:长房': '{"name":"长房","founder":"甲"}',
      'branch:二房': '{"name":"二房","founder":"乙"}',
      'archive:族谱序言': jsonEncode([
        {'title': '序', 'text': '族谱序言正文'}
      ]),
      'archive:家族相册': jsonEncode([
        {'title': '合影', 'image': base64Encode([1, 2, 3])}
      ]),
      'archive:墓葬档案': jsonEncode([
        {'title': '老墓', 'image': base64Encode([4, 5, 6])}
      ]),
      'archive:资料待考箱': jsonEncode([
        {'title': '待考', 'text': '二房待核对'}
      ]),
      'pending:dead1': '["x","y",1]',
    };
  final root = b.add('刘成礼', '始祖')
    ..info = {'branch': '长房', 'gender': '男', 'avatar': base64Encode([7, 8, 9])};
  final child = b.add('刘庆元', '', root, 1)..info = {'branch': '长房'};
  final grandChild = b.add('刘永汉', '', child, 1)..info = {'branch': '长房'};
  final otherBranch = b.add('刘庆康', '', root, 1)..info = {'branch': '二房'};
  final deletedSpouse = b.add('王氏', '', root, 0)..info = {'branch': '长房'};

  // Cross-member marriage & care links referencing deleted & other-branch members.
  root.info['婚姻 · ${deletedSpouse.id}'] = '王氏 · 已婚';
  root.info['marriage:${deletedSpouse.id}'] = '已婚';
  deletedSpouse.info['过继 子女 · ${child.id}'] = '刘庆元 · 过继';
  child.info['过继 · ${deletedSpouse.id}'] = '王氏 · 过继';
  otherBranch.info['收养 子女 · ${grandChild.id}'] = '刘永汉 · 收养';
  grandChild.info['收养 · ${otherBranch.id}'] = '刘庆康 · 收养';
  b.meta['行传:${root.id}'] = '始祖行传';
  b.meta['行传:${otherBranch.id}'] = '二房行传';
  b.meta['archive:个人相册:${otherBranch.id}'] = jsonEncode([
    {'title': '二房私照', 'image': base64Encode([9, 9])}
  ]);
  b.meta['archive:人生经历:${otherBranch.id}'] = jsonEncode([
    {'title': '二房经历', 'text': '私密'}
  ]);

  b.remove(deletedSpouse);
  return b;
}

void main() {
  test('prepareGuapuPayloadBook 清理回收站、悬空关联键并消除 careLinks 异常', () {
    final b = _sampleBook();
    final sanitized = prepareGuapuPayloadBook(b);
    expect(sanitized.trash, isEmpty);
    expect(sanitized.archived, isEmpty);
    expect(sanitized.meta.keys.any((k) => k.startsWith('pending:')), false);

    final root = sanitized.people.firstWhere((p) => p.name == '刘成礼');
    expect(root.info.keys.any((k) => k.startsWith('婚姻 · ')), false);
    expect(root.info.keys.any((k) => k.startsWith('marriage:')), false);

    // Full book export keeps clan archives and valid care links between active people.
    expect(sanitized.meta.containsKey('archive:家族相册'), true);
    final issues = <String>[];
    sanitized.careLinks(report: (_, msg) => issues.add(msg));
    expect(issues, isEmpty);
  });

  test('prepareGuapuPayloadBook 单房支导出隔离其他房支资料及跨房相册', () {
    final b = _sampleBook();
    // Simulate branch filter keeping only 长房.
    b.people.removeWhere((p) => p.info['branch'] != '长房');
    final ids = b.people.map((p) => p.id).toSet();
    b.links.removeWhere((e) => !ids.contains(e.$1) || !ids.contains(e.$2));

    final sanitized = prepareGuapuPayloadBook(b, branchScope: '长房');
    expect(sanitized.meta.containsKey('branch:长房'), true);
    expect(sanitized.meta.containsKey('branch:二房'), false);
    expect(sanitized.meta.containsKey('archive:家族相册'), false);
    expect(sanitized.meta.containsKey('archive:墓葬档案'), false);
    expect(sanitized.meta.containsKey('archive:资料待考箱'), false);
    expect(sanitized.meta.containsKey('archive:族谱序言'), true);
    expect(sanitized.meta['origins'], '明永乐二年迁徙而来');
    expect(sanitized.meta['words'], '嗣祥成庆永 镇泽林焕培');
    expect(sanitized.meta.keys.any((k) => k.startsWith('archive:个人相册:')), false);
    expect(sanitized.meta.keys.any((k) => k.startsWith('archive:人生经历:')), false);

    // Care key pointing to excluded other-branch member must be stripped.
    final grandChild = sanitized.people.firstWhere((p) => p.name == '刘永汉');
    expect(grandChild.info.keys.any((k) => k.startsWith('收养 · ')), false);
    final issues = <String>[];
    sanitized.careLinks(report: (_, msg) => issues.add(msg));
    expect(issues, isEmpty);
  });

  test('prepareGuapuPayloadBook stripPhotos 剥离头像和相册图片但保留文字与关系', () {
    final b = _sampleBook();
    final sanitized = prepareGuapuPayloadBook(b, stripPhotos: true);
    for (final p in sanitized.people) {
      expect(p.info.containsKey('avatar'), false);
    }
    final album = jsonDecode(sanitized.meta['archive:家族相册']!) as List;
    expect((album.single as Map).containsKey('image'), false);
    expect((album.single as Map)['title'], '合影');
    expect(sanitized.links.length, b.links.length);
  });

  test('PNG iTXt 内嵌与无损解码往返', () {
    final b = prepareGuapuPayloadBook(_sampleBook());
    final backupJson = (Library()..books.add(b)).backup();
    final env = GuapuCodec.encodeEnvelope(
      backupJson,
      options: {'showSpouses': true, 'showNotes': true},
    );
    final pngWithData = GuapuCodec.embedInPng(_minimalPng, env);

    expect(GuapuCodec.isPng(pngWithData), true);
    expect(GuapuCodec.isGuapuCandidate(pngWithData), true);

    final decoded = GuapuCodec.decode(pngWithData);
    expect(decoded.sourceFormat, 'png');
    expect(decoded.options['showSpouses'], true);
    expect(decoded.library.books.single.title, '测试族谱');
    expect(decoded.library.books.single.people.length, b.people.length);
    expect(decoded.library.books.single.links.length, b.links.length);
    expect(decoded.library.books.single.meta['origins'], '明永乐二年迁徙而来');
  });

  test('PNG 篡改校验失败、普通图片与截断文件清晰报错', () {
    final b = prepareGuapuPayloadBook(_sampleBook());
    final env = GuapuCodec.encodeEnvelope((Library()..books.add(b)).backup());
    final pngWithData = Uint8List.fromList(GuapuCodec.embedInPng(_minimalPng, env));

    // Tamper one byte inside the iTXt chunk payload (before IEND).
    pngWithData[pngWithData.length - 20] ^= 0xFF;
    expect(() => GuapuCodec.decode(pngWithData), throwsA(isA<FormatException>()));

    // Plain PNG without guapu chunk -> helpful Chinese message.
    expect(
      () => GuapuCodec.decode(_minimalPng),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );

    // Random/JPG bytes -> helpful Chinese message.
    expect(
      () => GuapuCodec.decode(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );

    // Truncated PNG chunk -> FormatException, no RangeError.
    final truncated = Uint8List.fromList([
      ..._minimalPng.take(8),
      0, 0, 1, 0, // claims 256 bytes length
      ...ascii.encode('iTXt'),
      1, 2, 3,
    ]);
    expect(() => GuapuCodec.decode(truncated), throwsA(isA<FormatException>()));
  });

  test('PDF XMP /Metadata 内嵌与无损解码往返', () async {
    final b = prepareGuapuPayloadBook(_sampleBook());
    final backupJson = (Library()..books.add(b)).backup();
    final env = GuapuCodec.encodeEnvelope(
      backupJson,
      options: {'showSpouses': false, 'showNotes': true},
    );
    final doc = pw.Document(
      title: b.title,
      creator: '家谱',
      metadata: GuapuCodec.buildXmpMetadata(env),
    );
    doc.addPage(pw.Page(build: (_) => pw.SizedBox()));
    final pdfBytes = await doc.save();

    expect(GuapuCodec.isPdf(pdfBytes), true);
    expect(GuapuCodec.isGuapuCandidate(pdfBytes), true);

    final decoded = GuapuCodec.decode(pdfBytes);
    expect(decoded.sourceFormat, 'pdf');
    expect(decoded.options['showSpouses'], false);
    expect(decoded.library.books.single.title, '测试族谱');
    expect(decoded.library.books.single.people.length, b.people.length);
    expect(decoded.library.books.single.links.length, b.links.length);
  });

  test('PDF 篡改 SHA-256 拒绝与普通 PDF 清晰报错', () async {
    final plainDoc = pw.Document();
    plainDoc.addPage(pw.Page(build: (_) => pw.SizedBox()));
    final plainPdf = await plainDoc.save();
    expect(
      () => GuapuCodec.decode(plainPdf),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );

    final b = prepareGuapuPayloadBook(_sampleBook());
    final env = GuapuCodec.encodeEnvelope((Library()..books.add(b)).backup());
    final doc = pw.Document(metadata: GuapuCodec.buildXmpMetadata(env));
    doc.addPage(pw.Page(build: (_) => pw.SizedBox()));
    final pdfBytes = Uint8List.fromList(await doc.save());

    // Tamper sha256 attribute inside XMP XML.
    final marker = ascii.encode('sha256="');
    int pos = -1;
    for (int i = 0; i <= pdfBytes.length - marker.length; i++) {
      var match = true;
      for (int j = 0; j < marker.length; j++) {
        if (pdfBytes[i + j] != marker[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        pos = i + marker.length;
        break;
      }
    }
    expect(pos, greaterThan(0));
    pdfBytes[pos] = pdfBytes[pos] == 0x30 ? 0x31 : 0x30;
    expect(() => GuapuCodec.decode(pdfBytes), throwsA(isA<FormatException>()));
  });

  test('超限备份抛出 GuapuPayloadTooLargeException 且防解压炸弹', () {
    // Test payload size guard with custom small limit or real > max check via helper.
    expect(
      () => GuapuCodec.encodeEnvelope(
        'x' * (maxGuapuPayloadBytes + 1),
      ),
      throwsA(isA<GuapuPayloadTooLargeException>()),
    );

    // Build a tiny zlib stream that inflates to 65 MB of zeros (zip bomb).
    final hugeZeros = Uint8List(maxGuapuFileBytes + 1024 * 1024);
    final bombZlib = ZLibEncoder().encode(hugeZeros);
    final chunkData = BytesBuilder()
      ..add(ascii.encode('jiapu-guapu'))
      ..add([0, 1, 0, 0, 0])
      ..add(bombZlib);
    final dataBytes = chunkData.toBytes();
    final typeAndData = Uint8List.fromList([...ascii.encode('iTXt'), ...dataBytes]);
    final crc = getCrc32(typeAndData);
    final header = ByteData(4)..setUint32(0, dataBytes.length, Endian.big);
    final crcBytes = ByteData(4)..setUint32(0, crc, Endian.big);
    // Insert right before the 12-byte IEND chunk at end of _minimalPng.
    final iendOffset = _minimalPng.length - 12;
    final bombPng = Uint8List.fromList([
      ..._minimalPng.sublist(0, iendOffset),
      ...header.buffer.asUint8List(),
      ...typeAndData,
      ...crcBytes.buffer.asUint8List(),
      ..._minimalPng.sublist(iendOffset),
    ]);
    expect(bombPng.length, lessThan(200 * 1024));
    expect(() => GuapuCodec.decode(bombPng), throwsA(isA<FormatException>()));
  });

  test('PNG 遇 IEND 即停（容忍尾部填充），缺少 IEND 报结构损坏', () {
    final pngWithTrailing = Uint8List.fromList([..._minimalPng, 0x00, 0x00, 0x99, 0x99]);
    expect(
      () => GuapuCodec.decode(pngWithTrailing),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );

    // Strip the 12-byte IEND and leave 4 stray bytes -> missing IEND must report corruption.
    final missingIend = Uint8List.fromList([
      ..._minimalPng.sublist(0, _minimalPng.length - 12),
      0x00, 0x01, 0x02, 0x03,
    ]);
    expect(
      () => GuapuCodec.decode(missingIend),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('缺少结束标识'),
        ),
      ),
    );
  });

  test('多本族谱载荷、畸形内嵌备份与 PDF 非法 UTF-8 均确定性抛出中文 FormatException', () {
    // 1. Two books inside a single guapu envelope must be rejected as FormatException.
    final twoBooks = Library()
      ..books.add(Book('谱一')..add('甲', ''))
      ..books.add(Book('谱二')..add('乙', ''));
    final envTwo = GuapuCodec.encodeEnvelope(twoBooks.backup());
    final pngTwo = GuapuCodec.embedInPng(_minimalPng, envTwo);
    expect(
      () => GuapuCodec.decode(pngTwo),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('仅包含一本族谱'),
        ),
      ),
    );

    // 2. Malformed backup JSON ("[]") that triggers NoSuchMethodError inside Library.parse.
    final envMalformed = GuapuCodec.encodeEnvelope('[]');
    final pngMalformed = GuapuCodec.embedInPng(_minimalPng, envMalformed);
    expect(
      () => GuapuCodec.decode(pngMalformed),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('挂谱内嵌族谱数据损坏'),
        ),
      ),
    );

    // 3. Corrupted UTF-8 byte inside PDF <jiapu:guapu>...</jiapu:guapu> tag.
    final badPdf = Uint8List.fromList([
      ...ascii.encode('%PDF-1.5\n<jiapu:guapu>'),
      0xFF, 0xFE, 0x80,
      ...ascii.encode('</jiapu:guapu>\n%%EOF'),
    ]);
    expect(
      () => GuapuCodec.decode(badPdf),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('挂谱 PDF 元数据编码损坏'),
        ),
      ),
    );
  });
}
