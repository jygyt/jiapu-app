import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/main.dart';
import 'package:jiapu/updater.dart';

class _TestServer {
  final HttpServer server;
  int checkRequests = 0;
  int downloadRequests = 0;
  String? lastChannel;

  Map<String, dynamic> Function(Uri uri) releaseBuilder;
  Future<void> Function(HttpRequest req)? onDownload;

  _TestServer._(
    this.server, {
    required this.releaseBuilder,
    this.onDownload,
  }) {
    server.listen(_handle);
  }

  static Future<_TestServer> start({
    required Map<String, dynamic> Function(Uri uri) releaseBuilder,
    Future<void> Function(HttpRequest req)? onDownload,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return _TestServer._(
      server,
      releaseBuilder: releaseBuilder,
      onDownload: onDownload,
    );
  }

  String get baseUrl => 'http://${server.address.address}:${server.port}';

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    if (path.endsWith('/check-update')) {
      checkRequests++;
      lastChannel = req.uri.queryParameters['channel'];
      final body = jsonEncode({'code': 0, 'data': releaseBuilder(req.uri)});
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(body);
      await req.response.close();
      return;
    }
    if (path.startsWith('/api/public/downloads/')) {
      downloadRequests++;
      if (onDownload != null) {
        await onDownload!(req);
      } else {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
      return;
    }
    req.response.statusCode = HttpStatus.notFound;
    await req.response.close();
  }

  Future<void> close() => server.close(force: true);
}

void main() {
  HttpOverrides? previousHttpOverrides;

  setUp(() {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previousHttpOverrides;
  });

  Library sampleLibrary() {
    final lib = Library();
    final b = Book('陈氏家谱');
    b.add('陈甲', '');
    lib.books.add(b);
    return lib;
  }

  Uint8List makePayload(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = (i * 17 + 13) & 0xFF;
    }
    return bytes;
  }

  String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  Future<void> pumpUntil(
    WidgetTester t,
    bool Function() condition, {
    int maxTicks = 80,
  }) async {
    for (var i = 0; i < maxTicks; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump();
      if (condition()) {
        await t.pump(const Duration(milliseconds: 300));
        return;
      }
    }
    fail('Condition not reached within ${maxTicks * 25}ms');
  }

  testWidgets('普通更新弹窗展示日志、备份入口并支持忽略此版本', (t) async {
    final cacheDir = (await t.runAsync(
      () => Directory.systemTemp.createTemp('jiapu_ui_update_normal_'),
    ))!;
    addTearDown(() async {
      await t.runAsync(() async {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      });
    });

    final payload = makePayload(2048);
    final server = (await t.runAsync(() => _TestServer.start(
          releaseBuilder: (_) => {
            'hasUpdate': true,
            'forceUpdate': false,
            'channel': 'stable',
            'latestVersion': '5.1.0',
            'versionCode': 51,
            'minSupportedCode': 40,
            'platform': 'android',
            'arch': 'arm64-v8a',
            'releaseId': 11,
            'fileName': 'jiapu-5.1.0.apk',
            'fileSize': 2 * 1024 * 1024,
            'sha256': sha256Hex(payload),
            'changelog': '修复若干问题\n优化族谱渲染',
            'downloadPath': '/api/public/downloads/11',
            'publishedAt': '2026-12-25T06:00:00Z',
          },
        )))!;
    addTearDown(() async => t.runAsync(() => server.close()));

    final prefs = <String, String>{};
    var backupCalls = 0;
    final bridge = UpdateBridge(
      updater: AppUpdater(
        config: UpdateConfig(baseUrl: server.baseUrl, allowHttp: true),
        getPref: (k) async => prefs[k],
        setPref: (k, v) async {
          if (v == null) {
            prefs.remove(k);
          } else {
            prefs[k] = v;
          }
        },
      ),
      loadAppInfo: () async => DeviceAppInfo(
        packageName: 'cn.jiapu.jiapu',
        versionName: '5.0.0',
        versionCode: 50,
        abis: const ['arm64-v8a'],
        cacheDir: cacheDir.path,
      ),
      canInstallPackages: () async => true,
      openInstallPermission: () async => true,
      installApk: (_) async => true,
      onExportBackup: () async {
        backupCalls++;
      },
    );

    await t.pumpWidget(App(sampleLibrary(), (_) async {}, updateBridge: bridge));
    await pumpUntil(t, () => find.text('发现新版本 5.1.0').evaluate().isNotEmpty);

    expect(find.text('发现新版本 5.1.0'), findsOneWidget);
    expect(find.textContaining('修复若干问题'), findsOneWidget);
    expect(find.textContaining('优化族谱渲染'), findsOneWidget);
    expect(find.textContaining('升级为覆盖安装'), findsOneWidget);
    expect(find.textContaining('先导出一次备份'), findsOneWidget);
    expect(find.text('稍后再说'), findsOneWidget);
    expect(find.text('忽略此版本'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);

    await t.tap(find.text('先导出备份'));
    await t.pumpAndSettle();
    expect(backupCalls, 1);

    await t.tap(find.text('忽略此版本'));
    await t.pumpAndSettle();
    expect(find.text('发现新版本 5.1.0'), findsNothing);
    expect(prefs[AppUpdater.prefIgnoredCode], '51');
    expect(prefs[AppUpdater.prefLastPromptAt], isNotNull);
  });

  testWidgets('强制更新弹窗禁止返回关闭但保留先导出备份与立即更新', (t) async {
    final cacheDir = (await t.runAsync(
      () => Directory.systemTemp.createTemp('jiapu_ui_update_force_'),
    ))!;
    addTearDown(() async {
      await t.runAsync(() async {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      });
    });

    final payload = makePayload(1024);
    var failDownload = true;
    final server = (await t.runAsync(() => _TestServer.start(
          releaseBuilder: (_) => {
            'hasUpdate': true,
            'forceUpdate': true,
            'channel': 'stable',
            'latestVersion': '6.0.0',
            'versionCode': 60,
            'minSupportedCode': 60,
            'platform': 'android',
            'arch': 'arm64-v8a',
            'releaseId': 20,
            'fileName': 'jiapu-6.0.0.apk',
            'fileSize': 4 * 1024 * 1024,
            'sha256': sha256Hex(payload),
            'changelog': '重要数据兼容性升级',
            'downloadPath': '/api/public/downloads/20',
            'publishedAt': '2026-12-25T06:00:00Z',
          },
          onDownload: (req) async {
            if (failDownload) {
              req.response.statusCode = HttpStatus.internalServerError;
              await req.response.close();
              return;
            }
            req.response
              ..statusCode = HttpStatus.ok
              ..contentLength = payload.length
              ..add(payload);
            await req.response.close();
          },
        )))!;
    addTearDown(() async => t.runAsync(() => server.close()));

    final prefs = <String, String>{};
    var backupCalls = 0;
    final installedPaths = <String>[];
    final bridge = UpdateBridge(
      updater: AppUpdater(
        config: UpdateConfig(baseUrl: server.baseUrl, allowHttp: true),
        getPref: (k) async => prefs[k],
        setPref: (k, v) async {
          if (v == null) {
            prefs.remove(k);
          } else {
            prefs[k] = v;
          }
        },
      ),
      loadAppInfo: () async => DeviceAppInfo(
        packageName: 'cn.jiapu.jiapu',
        versionName: '5.0.0',
        versionCode: 50,
        abis: const ['arm64-v8a'],
        cacheDir: cacheDir.path,
      ),
      canInstallPackages: () async => true,
      openInstallPermission: () async => true,
      installApk: (path) async {
        installedPaths.add(path);
        return true;
      },
      onExportBackup: () async {
        backupCalls++;
      },
    );

    await t.pumpWidget(App(sampleLibrary(), (_) async {}, updateBridge: bridge));
    await pumpUntil(
      t,
      () => find.text('发现新版本 6.0.0 · 必须更新').evaluate().isNotEmpty,
    );

    expect(find.text('稍后再说'), findsNothing);
    expect(find.text('忽略此版本'), findsNothing);
    expect(find.text('先导出备份'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    expect(prefs[AppUpdater.prefLastPromptAt], isNull);

    // 尝试点击遮罩和系统返回均不能关闭强制更新弹窗
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);

    await t.tap(find.text('先导出备份'));
    await t.pumpAndSettle();
    expect(backupCalls, 1);
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);

    // 下载失败后必须提示错误并重新弹出不可关闭的强制更新弹窗
    await t.tap(find.text('立即更新'));
    await pumpUntil(
      t,
      () =>
          server.downloadRequests == 1 &&
          find.textContaining('下载或校验失败').evaluate().isNotEmpty,
    );
    await t.pumpAndSettle();
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);
    expect(prefs[AppUpdater.prefLastPromptAt], isNull);

    // 安装器拉起返回 true 后仍须保持强制更新拦截，再次点击复用已校验 APK 不重复下载
    failDownload = false;
    await t.tap(find.text('立即更新'));
    await pumpUntil(t, () => installedPaths.length == 1);
    await t.pumpAndSettle();
    expect(installedPaths.single, endsWith('release-20-60.apk'));
    final downloadsAfterInstall = server.downloadRequests;
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);

    await t.tap(find.text('立即更新'));
    await pumpUntil(t, () => installedPaths.length == 2);
    await t.pumpAndSettle();
    expect(server.downloadRequests, downloadsAfterInstall);
    expect(find.text('发现新版本 6.0.0 · 必须更新'), findsOneWidget);
    expect(prefs[AppUpdater.prefLastPromptAt], isNull);
  });

  testWidgets('下载进度弹窗兼容未知大小并支持取消与未授权权限引导', (t) async {
    final cacheDir = (await t.runAsync(
      () => Directory.systemTemp.createTemp('jiapu_ui_update_download_'),
    ))!;
    addTearDown(() async {
      await t.runAsync(() async {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      });
    });

    final payload = makePayload(65536);
    final releaseGate = Completer<void>();
    var streamSlow = true;

    final server = (await t.runAsync(() => _TestServer.start(
          releaseBuilder: (_) => {
            'hasUpdate': true,
            'forceUpdate': false,
            'channel': 'stable',
            'latestVersion': '5.2.0',
            'versionCode': 52,
            'minSupportedCode': 40,
            'platform': 'android',
            'arch': 'arm64-v8a',
            'releaseId': 30,
            'fileName': 'jiapu-5.2.0.apk',
            'fileSize': 0,
            'sha256': sha256Hex(payload),
            'changelog': '支持未知大小分块下载',
            'downloadPath': '/api/public/downloads/30',
            'publishedAt': '2026-12-25T06:00:00Z',
          },
          onDownload: (req) async {
            final res = req.response;
            res.statusCode = HttpStatus.ok;
            res.headers.chunkedTransferEncoding = true;
            res.add(payload.sublist(0, 16384));
            await res.flush();
            if (streamSlow) {
              try {
                await releaseGate.future
                    .timeout(const Duration(seconds: 5));
              } catch (_) {}
              try {
                res.add(payload.sublist(16384));
                await res.flush();
                await res.close();
              } catch (_) {}
              return;
            }
            res.add(payload.sublist(16384));
            await res.flush();
            await res.close();
          },
        )))!;
    addTearDown(() async {
      if (!releaseGate.isCompleted) releaseGate.complete();
      await t.runAsync(() => server.close());
    });

    final prefs = <String, String>{};
    var canInstall = false;
    var openedSettings = 0;
    String? installedPath;

    final bridge = UpdateBridge(
      updater: AppUpdater(
        config: UpdateConfig(baseUrl: server.baseUrl, allowHttp: true),
        getPref: (k) async => prefs[k],
        setPref: (k, v) async {
          if (v == null) {
            prefs.remove(k);
          } else {
            prefs[k] = v;
          }
        },
      ),
      loadAppInfo: () async => DeviceAppInfo(
        packageName: 'cn.jiapu.jiapu',
        versionName: '5.0.0',
        versionCode: 50,
        abis: const ['arm64-v8a'],
        cacheDir: cacheDir.path,
      ),
      canInstallPackages: () async => canInstall,
      openInstallPermission: () async {
        openedSettings++;
        return true;
      },
      installApk: (path) async {
        installedPath = path;
        return true;
      },
    );

    await t.pumpWidget(App(sampleLibrary(), (_) async {}, updateBridge: bridge));
    await pumpUntil(t, () => find.text('发现新版本 5.2.0').evaluate().isNotEmpty);

    // 未知大小：应展示不定进度条，并支持取消下载
    expect(find.textContaining('大小未知'), findsOneWidget);
    await t.tap(find.text('立即更新'));
    final dialogBar = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(LinearProgressIndicator),
    );
    await pumpUntil(
      t,
      () =>
          dialogBar.evaluate().isNotEmpty &&
          find.textContaining('已下载').evaluate().isNotEmpty,
    );
    final bar = t.widget<LinearProgressIndicator>(dialogBar);
    expect(bar.value, isNull);

    await t.tap(find.text('取消'));
    await pumpUntil(t, () => find.text('已取消下载').evaluate().isNotEmpty);
    if (!releaseGate.isCompleted) releaseGate.complete();
    final downloadsAfterCancel = server.downloadRequests;

    // 重新检查并完成下载 -> 校验通过 -> 权限未授引导 -> 授权后继续安装且不重复下载
    streamSlow = false;
    await t.tap(find.text('更多').last);
    await t.pumpAndSettle();
    final checkTile = find.text('检查更新');
    await t.scrollUntilVisible(
      checkTile,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await t.tap(checkTile);
    await pumpUntil(t, () => find.text('发现新版本 5.2.0').evaluate().isNotEmpty);

    await t.tap(find.text('立即更新'));
    await pumpUntil(
      t,
      () => find.text('需要安装应用权限').evaluate().isNotEmpty,
    );
    final downloadsAfterVerify = server.downloadRequests;
    expect(downloadsAfterVerify, downloadsAfterCancel + 1);

    await t.tap(find.text('前往设置'));
    await t.pumpAndSettle();
    expect(openedSettings, 1);

    canInstall = true;
    await t.tap(find.text('继续安装'));
    await pumpUntil(t, () => installedPath != null);

    expect(installedPath, endsWith('release-30-52.apk'));
    expect(server.downloadRequests, downloadsAfterVerify);
  });

  testWidgets('更多页面展示应用更新面板并可切换自动检查与体验通道', (t) async {
    // 1. 未注入 updateBridge 且非 Android 时，不展示应用更新面板
    await t.pumpWidget(App(sampleLibrary(), (_) async {}));
    await t.pumpAndSettle();
    await t.tap(find.text('更多').last);
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).first, const Offset(0, -1500));
    await t.pumpAndSettle();
    expect(find.text('应用更新'), findsNothing);
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('更新通道'), findsNothing);

    // 2. 注入 updateBridge 且 autoCheck=0：冷启动零网络请求
    final cacheDir = (await t.runAsync(
      () => Directory.systemTemp.createTemp('jiapu_ui_update_settings_'),
    ))!;
    addTearDown(() async {
      await t.runAsync(() async {
        if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
      });
    });

    final server = (await t.runAsync(() => _TestServer.start(
          releaseBuilder: (uri) => {
            'hasUpdate': false,
            'forceUpdate': false,
            'channel': uri.queryParameters['channel'] ?? 'stable',
          },
        )))!;
    addTearDown(() async => t.runAsync(() => server.close()));

    final prefs = <String, String>{AppUpdater.prefAutoCheck: '0'};
    final bridge = UpdateBridge(
      updater: AppUpdater(
        config: UpdateConfig(baseUrl: server.baseUrl, allowHttp: true),
        getPref: (k) async => prefs[k],
        setPref: (k, v) async {
          if (v == null) {
            prefs.remove(k);
          } else {
            prefs[k] = v;
          }
        },
      ),
      loadAppInfo: () async => DeviceAppInfo(
        packageName: 'cn.jiapu.jiapu',
        versionName: '5.0.0',
        versionCode: 50,
        abis: const ['arm64-v8a'],
        cacheDir: cacheDir.path,
      ),
      canInstallPackages: () async => true,
      openInstallPermission: () async => true,
      installApk: (_) async => true,
    );

    await t.pumpWidget(
      App(sampleLibrary(), (_) async {}, key: UniqueKey(), updateBridge: bridge),
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await t.pumpAndSettle();
    expect(server.checkRequests, 0);

    await t.tap(find.text('更多').last);
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('应用更新'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();

    expect(find.text('应用更新'), findsOneWidget);
    expect(find.textContaining('当前版本 5.0.0 (#50)'), findsOneWidget);
    expect(find.text('正式版'), findsOneWidget);

    final switchTile = find.widgetWithText(SwitchListTile, '启动时自动检查更新');
    expect(switchTile, findsOneWidget);
    expect(t.widget<SwitchListTile>(switchTile).value, isFalse);
    await t.tap(switchTile);
    await t.pumpAndSettle();
    expect(prefs[AppUpdater.prefAutoCheck], '1');
    expect(t.widget<SwitchListTile>(switchTile).value, isTrue);

    await t.tap(find.text('更新通道'));
    await t.pumpAndSettle();
    await t.tap(find.text('体验版 (beta)'));
    await t.pumpAndSettle();
    expect(find.textContaining('体验版'), findsWidgets);
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(prefs[AppUpdater.prefChannel], 'beta');

    // 确认立即检查更新
    await t.tap(find.text('确认'));
    await pumpUntil(
      t,
      () =>
          server.checkRequests == 1 &&
          find.text('当前已是最新版本 (5.0.0)').evaluate().isNotEmpty,
    );
    expect(server.lastChannel, 'beta');
    expect(find.text('体验版（Beta）'), findsOneWidget);
  });
}
