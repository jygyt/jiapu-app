import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/guapu.dart';
import 'package:jiapu/guapu_codec.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/records.dart';
import 'package:jiapu/recovery.dart';

Book _makeFamily() {
  final b = Book('劉氏族譜')
    ..meta = {
      'offset': '3',
      'start': '1',
      'words': '嗣祥成庆永 镇泽林焕培',
      'origins': '明永乐二年迁徙而来',
    };
  final root = b.add('刘成礼', '')..info = {'state': '已故', 'gender': '男'};
  b.add('刘庆元', '', root, 1)..info = {'state': '在世', 'gender': '男'};
  return b;
}

void main() {
  testWidgets('更多页展示传统挂谱导入入口，导出中心展示传统挂谱 PDF 与 PNG', (t) async {
    final lib = Library()..books.add(_makeFamily());
    await t.pumpWidget(App(lib, (s) async {}));
    await t.pumpAndSettle();

    await t.tap(find.text('更多'));
    await t.pumpAndSettle();

    final listView = find.byType(Scrollable).first;
    await t.scrollUntilVisible(
      find.text('传统挂谱导入'),
      300,
      scrollable: listView,
    );
    await t.ensureVisible(find.text('传统挂谱导入'));
    await t.pumpAndSettle();
    expect(find.text('传统挂谱导入'), findsOneWidget);

    await t.scrollUntilVisible(
      find.text('导出中心'),
      300,
      scrollable: listView,
    );
    await t.ensureVisible(find.text('导出中心'));
    await t.pumpAndSettle();
    await t.tap(find.text('导出中心'));
    await t.pumpAndSettle();

    expect(find.text('传统挂谱 PDF'), findsOneWidget);
    expect(find.text('传统挂谱 PNG'), findsOneWidget);
    expect(find.text('族谱长图 PNG'), findsOneWidget);
    expect(find.text('世系册 PDF'), findsOneWidget);
    expect(find.text('传统竖排 PDF'), findsOneWidget);
    expect(find.text('成员表 Excel'), findsOneWidget);
    expect(find.text('本谱备份 JSON'), findsOneWidget);
  });

  testWidgets('decodeBackupBytes 统一识别 JSON 与挂谱 PNG/PDF 并拒绝隐私挂谱', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final b = _makeFamily();
    final backupStr = (Library()..books.add(prepareGuapuPayloadBook(b))).backup();
    final jsonBytes = Uint8List.fromList(utf8.encode(backupStr));

    final fromJson = await decodeBackupBytes(ctx, jsonBytes);
    expect(fromJson?.books.single.title, '劉氏族譜');

    final pngBytes = (await t.runAsync(
      () => GuapuRenderer(
        b,
        options: const GuapuOptions(hide: false),
      ).renderPng(backupJson: backupStr),
    ))!;
    final fromPng = await decodeBackupBytes(ctx, pngBytes);
    expect(fromPng?.books.single.people.length, 2);

    final pdfBytes = (await t.runAsync(
      () => GuapuRenderer(
        b,
        options: const GuapuOptions(hide: false),
      ).renderPdf(backupJson: backupStr),
    ))!;
    final fromPdf = await decodeBackupBytes(ctx, pdfBytes);
    expect(fromPdf?.books.single.people.length, 2);

    final privacyPng = (await t.runAsync(
      () => GuapuRenderer(
        b,
        options: const GuapuOptions(hide: true),
      ).renderPng(backupJson: backupStr),
    ))!;
    await expectLater(
      () => decodeBackupBytes(ctx, privacyPng),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );

    // Ordinary JPEG photo picked via backup/merge picker shows Chinese guidance, not raw UTF-8 error.
    final plainJpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46]);
    await expectLater(
      () => decodeBackupBytes(ctx, plainJpg),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          guapuMissingPayloadMessage,
        ),
      ),
    );
  });

  testWidgets('协同闭环：导出挂谱 PDF -> 亲友导回增补 -> 再导出 -> 原谱增量合并精准对齐', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final master = _makeFamily();
    final masterBackup =
        (Library()..books.add(prepareGuapuPayloadBook(master))).backup();
    final firstPdf = (await t.runAsync(
      () => GuapuRenderer(
        master,
        options: const GuapuOptions(hide: false),
      ).renderPdf(backupJson: masterBackup),
    ))!;

    // Relative imports the PDF, adds a new descendant, and re-exports a PDF.
    final relativeBook = (await decodeBackupBytes(ctx, firstPdf))!.books.single;
    final parent = relativeBook.people.firstWhere((p) => p.name == '刘庆元');
    relativeBook.add('刘永新', '新生儿', parent, 1);

    final updatedBackup =
        (Library()..books.add(prepareGuapuPayloadBook(relativeBook))).backup();
    final secondPdf = (await t.runAsync(
      () => GuapuRenderer(
        relativeBook,
        options: const GuapuOptions(hide: false),
      ).renderPdf(backupJson: updatedBackup),
    ))!;

    // Master receives the updated PDF and merges it incrementally by Person.id.
    final returnedBook = (await decodeBackupBytes(ctx, secondPdf))!.books.single;
    final plan = MergePlan(master, returnedBook);
    expect(plan.blocked, isEmpty);
    expect(plan.matches.length, 2);
    expect(plan.fresh.map((p) => p.name).toList(), ['刘永新']);

    final skipped = <String>[];
    final merged = plan.build({}, skipped);
    expect(skipped, isEmpty);
    expect(merged.people.length, 3);
    expect(merged.links.length, 2);
  });
}
