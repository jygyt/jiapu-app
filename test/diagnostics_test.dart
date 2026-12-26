import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/diagnostics.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/recovery.dart';

void main() {
  test('诊断日志支持脱敏、条数上限、落盘重启加载与清空', () async {
    final dir = Directory.systemTemp.createTempSync();
    try {
      final path = '${dir.path}/diagnostics.log';
      final log = DiagnosticLog(maxEntries: 3);
      await log.attach(path);

      log.record(
        'updater',
        StateError('Authorization: Bearer secret_abc123 token=xyz password=pass'),
        StackTrace.current,
      );
      for (int i = 0; i < 4; i++) {
        log.record('commit', FormatException('err-$i'));
      }
      await log.flush();

      expect(log.entries().length, 3);
      expect(log.entries().first, contains('err-3'));
      expect(log.entries().last, contains('err-1'));

      final reloaded = DiagnosticLog(maxEntries: 3);
      await reloaded.attach(path);
      expect(reloaded.entries().length, 3);
      expect(reloaded.exportText(), contains('err-3'));

      final sanitized = DiagnosticLog.sanitize(
        'Bearer top-secret-token &password=123456&token=abc&secret=xyz',
      );
      expect(sanitized, isNot(contains('top-secret-token')));
      expect(sanitized, isNot(contains('123456')));
      expect(sanitized, isNot(contains('token=abc')));
      expect(sanitized, isNot(contains('secret=xyz')));

      await reloaded.clear();
      expect(reloaded.entries(), isEmpty);
      expect(File(path).existsSync(), false);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('全局 FlutterError 捕获记录异常并保留原处理链', () {
    final log = DiagnosticLog();
    final original = FlutterError.onError;
    FlutterErrorDetails? forwarded;
    try {
      log.installGlobalHandlers(
        previousFlutterError: (details) => forwarded = details,
        installPlatformHandler: false,
      );
      final details = FlutterErrorDetails(
        exception: StateError('boom'),
        library: 'test',
      );
      FlutterError.onError!(details);
      expect(forwarded, same(details));
      expect(log.entries().single, contains('boom'));
      expect(log.entries().single, contains('[flutter/test]'));
    } finally {
      FlutterError.onError = original;
    }
  });

  testWidgets('更多页面与恢复页可打开并清空运行诊断日志', (t) async {
    await diagnostics.clear();
    diagnostics.record('commit', StateError('模拟写入异常'));
    final lib = Library()..books.add(Book('谱'));
    await t.pumpWidget(App(lib, (s) async {}));
    await t.pumpAndSettle();

    await t.tap(find.text('更多').last);
    await t.pumpAndSettle();
    final tile = find.text('运行诊断日志');
    await t.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await t.tap(tile);
    await t.pumpAndSettle();

    expect(find.textContaining('模拟写入异常'), findsOneWidget);
    await t.tap(find.text('清空'));
    await t.pumpAndSettle();
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(find.text('暂无异常记录'), findsOneWidget);
    expect(diagnostics.entries(), isEmpty);

    await t.pumpWidget(MaterialApp(home: Recovery(() {})));
    await t.pumpAndSettle();
    expect(find.text('查看诊断日志'), findsOneWidget);
  });
}
