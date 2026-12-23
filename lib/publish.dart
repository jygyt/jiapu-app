import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:archive/archive.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'book.dart';
import 'layout.dart';
import 'tree.dart';

class Publication {
  final Book book;
  final bool hide;
  late final int offset = book.offset;
  late final List<Person> people = book.people.toList()
    ..sort((a, b) => a.level.compareTo(b.level));
  late final ids = {for (final p in people) p.id: p};
  Publication(this.book, {this.hide = true});
  bool private(Person p) => hide && p.info['state'] != '已故';
  String name(Person p) => private(p) ? '隐私成员' : p.name;
  String field(Person p, String k) => private(p) ? '' : p.info[k] ?? '';
  late final related = buildRelated();
  Map<(String, int), List<String>> buildRelated() {
    final map = <(String, int), List<String>>{};
    for (final (a, c, k) in book.links) {
      (map[(c, k)] ??= []).add(name(ids[a]!));
      if (k == 0) (map[(a, k)] ??= []).add(name(ids[c]!));
    }
    return map;
  }

  String relatives(Person p, int kind) =>
      related[(p.id, kind)]?.join('、') ?? '';
  String manuscript(Person p) => hide ? '' : book.meta['行传:${p.id}'] ?? '';

  List<List<String>> rows() => [
        [
          '世代',
          '姓名',
          '性别',
          '房支',
          '字辈',
          '出生',
          '逝世',
          '籍贯',
          '家长',
          '配偶',
          '历史纪年',
          '资料来源',
          '生平'
        ],
        for (final p in people)
          [
            '${p.level + offset}',
            name(p),
            for (final k in [
              'gender',
              'branch',
              'word',
              'birth',
              'death',
              'native'
            ])
              field(p, k),
            relatives(p, 1),
            relatives(p, 0),
            field(p, 'era'),
            field(p, 'source'),
            field(p, 'bio')
          ]
      ];
  Uint8List excel() {
    final z = Archive();
    void add(String file, String content) => z.addFile(ArchiveFile.string(
        file, '<?xml version="1.0" encoding="UTF-8"?>$content'));
    const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
    const rel =
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
    String ref(String type, String path) =>
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="$rel/$type" Target="$path"/></Relationships>';
    add('[Content_Types].xml',
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>');
    add('_rels/.rels', ref('officeDocument', 'xl/workbook.xml'));
    add('xl/workbook.xml',
        '<workbook xmlns="$ns" xmlns:r="$rel"><sheets><sheet name="成员" sheetId="1" r:id="rId1"/></sheets></workbook>');
    add('xl/_rels/workbook.xml.rels',
        ref('worksheet', 'worksheets/sheet1.xml'));
    final sheet = StringBuffer(
        '<worksheet xmlns="$ns"><cols><col min="1" max="13" width="19" customWidth="1"/></cols><sheetData>');
    for (final row in rows()) {
      sheet.write('<row>');
      for (final v in row) {
        if (v.length > 32767)
          throw const FormatException('单格资料超过 Excel 上限，请缩短生平');
        final text = v
            .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
            .replaceAll('&', '&amp;')
            .replaceAll('<', '&lt;')
            .replaceAll('>', '&gt;');
        sheet.write(
            '<c t="inlineStr"><is><t xml:space="preserve">$text</t></is></c>');
      }
      sheet.write('</row>');
    }
    add('xl/worksheets/sheet1.xml', '$sheet</sheetData></worksheet>');
    return Uint8List.fromList(ZipEncoder().encode(z));
  }

  void text(Canvas c, String s, double x, double y, double size, double w,
      {Color color = pine, bool center = false}) {
    final t = TextPainter(
        text: TextSpan(
            text: s,
            style: TextStyle(fontSize: size, color: color, height: 1.2)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
        textAlign: center ? TextAlign.center : TextAlign.left)
      ..layout(minWidth: w, maxWidth: w);
    t.paint(c, Offset(x, y));
    t.dispose();
  }

  Future<Uint8List> raster(
      Size size, double scale, void Function(Canvas) draw) async {
    final r = ui.PictureRecorder();
    final canvas = Canvas(r)..scale(scale);
    canvas.drawColor(const Color(0xfffaf7ee), BlendMode.src);
    draw(canvas);
    final pic = r.endRecording();
    final image = await pic.toImage(
        (size.width * scale).ceil(), (size.height * scale).ceil());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    pic.dispose();
    return bytes!.buffer.asUint8List();
  }

  Future<Uint8List> png() {
    if (people.isEmpty) throw const FormatException('请先添加成员');
    final layout = Pedigree(book, {});
    final size =
        Size(max(420, layout.size.width - 320), layout.size.height - 330);
    final scale = min(
        3.0,
        min(12000 / size.longestSide,
            sqrt(14000000 / (size.width * size.height))));
    if (scale < .85) throw const FormatException('全图过大，请先选择房支导出');
    final care = hide ? <CareLink>[] : book.careLinks();
    return raster(size, scale, (c) {
      text(c, book.title, 20, 18, 25, size.width - 40, center: true);
      text(c, '${people.length} 人   ·   亲子实线   配偶虚线', 20, 55, 13,
          size.width - 40,
          center: true, color: seal);
      if (care.isNotEmpty)
        text(c, '紫色虚线 · 收养、继亲或过继', 20, 76, 13, size.width - 40,
            center: true, color: careInk);
      c.translate((size.width - layout.size.width) / 2, -145);
      Lines(book, layout, {}, care: care).paint(c, layout.size);
      for (final p in people) {
        final pos = layout.points[p.id]!;
        final rect = RRect.fromRectAndRadius(
            Rect.fromCenter(center: pos, width: 124, height: 100),
            const Radius.circular(9));
        c.drawRRect(rect, Paint()..color = Colors.white);
        c.drawRRect(
            rect,
            Paint()
              ..color = pine
              ..style = PaintingStyle.stroke);
        text(c, '第 ${p.level + offset} 世', pos.dx - 58, pos.dy - 37, 13, 116,
            center: true, color: seal);
        text(c, name(p), pos.dx - 58, pos.dy - 14, 19, 116, center: true);
        text(c, field(p, 'branch'), pos.dx - 58, pos.dy + 17, 13, 116,
            center: true);
      }
    });
  }

  Future<Uint8List> document(bool vertical, {bool a3 = false}) async {
    final doc = pw.Document();
    final entries = <String>[];
    final capacity = vertical ? 33 : 52;
    final count = vertical ? 19 : 38;
    final index = <int, int>{};
    final sheet = a3 ? PdfPageFormat.a3 : PdfPageFormat.a4;
    Future<void> front(void Function(Canvas) draw) async {
      final pixels = await raster(const Size(1240, 1754), 1, (c) {
        c.drawRect(
            const Rect.fromLTRB(48, 48, 1192, 1706),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3
              ..color = pine);
        draw(c);
      });
      final image = pw.MemoryImage(pixels);
      doc.addPage(pw.Page(
          pageFormat: sheet,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Center(child: pw.Image(image))));
    }

    for (final p in people) {
      index.putIfAbsent(p.level + offset, () => entries.length ~/ count + 1);
      final record = [
        '第 ${p.level + offset} 世',
        name(p),
        field(p, 'branch'),
        if (manuscript(p).isNotEmpty) '行传 ${manuscript(p)}',
        if (relatives(p, 1).isNotEmpty) '家长 ${relatives(p, 1)}',
        if (relatives(p, 0).isNotEmpty) '配偶 ${relatives(p, 0)}',
        for (final item in {
          'birth': '生',
          'death': '卒',
          'lunarBirth': '农历生',
          'lunarDeath': '农历卒',
          'era': '纪年',
          'courtesy': '字',
          'art': '号',
          'alias': '别名',
          'birthText': '生考',
          'deathText': '卒考',
          'migration': '迁徙',
          'grave': '安葬',
          'native': '籍贯',
          'bio': '生平',
          'source': '来源'
        }.entries)
          if (field(p, item.key).isNotEmpty &&
              !(item.key == 'bio' && manuscript(p).isNotEmpty))
            '${item.value} ${field(p, item.key)}'
      ]
          .where((s) => s.isNotEmpty)
          .join('　')
          .replaceAll('\n', ' ')
          .characters
          .toList();
      for (int i = 0; i < record.length; i += capacity)
        entries.add(record.skip(i).take(capacity).join());
      entries.add('');
    }
    await front((c) {
      text(c, book.title, 90, 610, 80, 1060, center: true);
      text(c, vertical ? '世 系 册   ·   竖 排' : '世 系 册   ·   横 排', 90, 800, 38,
          1060,
          center: true, color: seal);
      text(c, '${index.length} 个世代    ${people.length} 位成员', 90, 980, 32, 1060,
          center: true);
      if (!hide) {
        for (final (i, k) in ['edition', 'compiled', 'editors'].indexed) {
          text(c, book.meta[k] ?? '', 90, 1100 + i * 76.0, 29, 1060,
              center: true);
        }
      }
      text(c, hide ? '隐私版' : '资料版', 90, 1510, 28, 1060, center: true);
    });
    for (int start = 0; start < index.length; start += 24) {
      await front((c) {
        text(c, '世代目录', 90, 120, 48, 1060, center: true);
        for (final (i, e) in index.entries.skip(start).take(24).indexed) {
          final y = 255 + i * 57.0;
          text(c, '第 ${e.key} 世', 140, y, 32, 700);
          text(c, '正文 ${e.value} 页', 895, y, 30, 255, color: seal);
        }
      });
    }
    final pages = max(1, (entries.length / count).ceil());
    for (int page = 0; page < pages; page++) {
      final bytes = await raster(const Size(1240, 1754), 1, (c) {
        final border = Paint()
          ..color = pine
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
        c.drawRect(const Rect.fromLTRB(48, 48, 1192, 1706), border);
        text(c, book.title, 90, 76, 44, 1060, center: true);
        text(c, '${page + 1} / $pages', 90, 1635, 24, 1060,
            center: true, color: seal);
        for (final (i, line)
            in entries.skip(page * count).take(count).indexed) {
          if (vertical) {
            final x = 1100 - i * 57.0;
            c.drawLine(Offset(x - 7, 170), Offset(x - 7, 1600),
                border..color = const Color(0xffd5cdbd));
            for (final (j, ch) in line.characters.indexed) {
              text(c, ch, x, 180 + j * 42.0, 33, 43, center: true);
            }
          } else {
            text(c, line, 88, 164 + i * 38.0, 20, 1060);
          }
        }
      });
      final image = pw.MemoryImage(bytes);
      doc.addPage(pw.Page(
          pageFormat: sheet,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Center(child: pw.Image(image))));
    }
    return doc.save();
  }
}
