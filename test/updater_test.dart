import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/storage.dart';
import 'package:jiapu/updater.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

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

  Future<({LocalStore store, Directory dir})> openTempStore() async {
    final dir = Directory.systemTemp.createTempSync('jiapu_updater_test_');
    final store = await LocalStore.open('${dir.path}${Platform.pathSeparator}t.db');
    return (store: store, dir: dir);
  }

  Future<void> disposeTempStore(LocalStore store, Directory dir) async {
    if (store.db.isOpen) await store.db.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  Uint8List makePayload(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = (i * 31 + 17) & 0xFF;
    }
    return bytes;
  }

  String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  Map<String, dynamic> validReleaseJson({
    bool hasUpdate = true,
    bool forceUpdate = false,
    String channel = 'stable',
    String latestVersion = '5.1.0',
    int versionCode = 51,
    int minSupportedCode = 40,
    int releaseId = 10,
    int fileSize = 1024,
    String? sha,
    String downloadPath = '/api/public/downloads/10',
    String changelog = '修复已知问题',
  }) =>
      {
        'hasUpdate': hasUpdate,
        'forceUpdate': forceUpdate,
        'channel': channel,
        'latestVersion': latestVersion,
        'versionCode': versionCode,
        'minSupportedCode': minSupportedCode,
        'platform': 'android',
        'arch': 'arm64-v8a',
        'releaseId': releaseId,
        'fileName': 'jiapu-$latestVersion.apk',
        'fileSize': fileSize,
        'sha256': sha ?? sha256Hex(utf8.encode('sample-apk-$releaseId')),
        'changelog': changelog,
        'downloadPath': downloadPath,
        'publishedAt': '2026-12-25T06:00:00Z',
      };

  Future<void> sendJson(
    HttpResponse res,
    Map<String, dynamic> body, {
    int statusCode = HttpStatus.ok,
    String? etag,
  }) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType.json;
    if (etag != null) {
      res.headers.set(HttpHeaders.etagHeader, etag);
    }
    res.write(jsonEncode(body));
    await res.close();
  }

  test('check_parses_200_and_reuses_304_etag_cache', () async {
    final env = await openTempStore();
    final seenRequests = <({Uri uri, String? ifNoneMatch})>[];
    final expectedSha = sha256Hex(utf8.encode('release-10'));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      seenRequests.add((
        uri: req.uri,
        ifNoneMatch: req.headers.value(HttpHeaders.ifNoneMatchHeader),
      ));
      if (seenRequests.length == 1) {
        await sendJson(
          req.response,
          {
            'code': 0,
            'message': 'ok',
            'data': validReleaseJson(
              releaseId: 10,
              versionCode: 51,
              sha: expectedSha.toUpperCase(),
            ),
          },
          etag: '"etag-v1"',
        );
      } else {
        req.response.statusCode = HttpStatus.notModified;
        await req.response.close();
      }
    });

    try {
      final updater = AppUpdater.forStore(
        UpdateConfig(
          baseUrl: 'http://127.0.0.1:${server.port}/',
          slug: 'jiapu',
          allowHttp: true,
        ),
        env.store,
      );
      final app = DeviceAppInfo.fromMap({
        'packageName': 'com.yunzai.jiapu',
        'versionName': '5.0.0',
        'versionCode': 50,
        'abis': ['arm64-v8a', 'armeabi-v7a'],
        'cacheDir': env.dir.path,
      });

      final first = await updater.check(
        app: app,
        manual: false,
        now: DateTime.utc(2026, 12, 25, 8, 0),
      );
      expect(first.fromCache304, isFalse);
      expect(first.shouldPrompt, isTrue);
      expect(first.info.hasUpdate, isTrue);
      expect(first.info.releaseId, 10);
      expect(first.info.versionCode, 51);
      expect(first.info.sha256.toLowerCase(), expectedSha);
      expect(first.info.downloadPath, '/api/public/downloads/10');
      expect(first.info.publishedAt, DateTime.utc(2026, 12, 25, 6, 0));

      expect(seenRequests.first.uri.path, '/api/public/software/jiapu/check-update');
      expect(seenRequests.first.uri.queryParameters, {
        'platform': 'android',
        'arch': 'arm64-v8a,armeabi-v7a',
        'versionCode': '50',
        'channel': 'stable',
      });
      expect(seenRequests.first.ifNoneMatch, isNull);

      final second = await updater.check(
        app: app,
        manual: false,
        now: DateTime.utc(2026, 12, 25, 8, 5),
      );
      expect(seenRequests.length, 2);
      expect(seenRequests[1].ifNoneMatch, '"etag-v1"');
      expect(second.fromCache304, isTrue);
      expect(second.shouldPrompt, isTrue);
      expect(second.info.releaseId, 10);
      expect(second.info.versionCode, 51);
      expect(second.info.sha256.toLowerCase(), expectedSha);
    } finally {
      await server.close(force: true);
      await disposeTempStore(env.store, env.dir);
    }
  });

  test('channel_switch_and_version_bump_invalidate_etag', () async {
    final env = await openTempStore();
    final requests = <({Map<String, String> query, String? ifNoneMatch})>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final q = req.uri.queryParameters;
      requests.add((
        query: q,
        ifNoneMatch: req.headers.value(HttpHeaders.ifNoneMatchHeader),
      ));
      if (requests.length == 4) {
        // Respond 200 without ETag to confirm stale ETag gets cleared.
        await sendJson(req.response, {
          'code': 0,
          'message': 'ok',
          'data': validReleaseJson(channel: q['channel']!, releaseId: 13),
        });
        return;
      }
      await sendJson(
        req.response,
        {
          'code': 0,
          'message': 'ok',
          'data': validReleaseJson(
            channel: q['channel']!,
            releaseId: 10 + requests.length,
          ),
        },
        etag: '"etag-${requests.length}"',
      );
    });

    try {
      final updater = AppUpdater.forStore(
        UpdateConfig(
          baseUrl: 'http://127.0.0.1:${server.port}',
          allowHttp: true,
        ),
        env.store,
      );
      final app50 = DeviceAppInfo(
        packageName: 'com.yunzai.jiapu',
        versionName: '5.0.0',
        versionCode: 50,
        abis: const ['arm64-v8a'],
        cacheDir: env.dir.path,
      );

      await updater.check(app: app50, manual: true);
      expect(await env.store.getPref(AppUpdater.prefEtag), '"etag-1"');

      await expectLater(
        () => updater.setChannel('nightly'),
        throwsA(isA<UpdateException>()),
      );

      await updater.setChannel('beta');
      expect(await updater.channel(), 'beta');
      expect(await env.store.getPref(AppUpdater.prefEtag), isNull);
      expect(await env.store.getPref(AppUpdater.prefEtagKey), isNull);
      expect(await env.store.getPref(AppUpdater.prefCachedResponse), isNull);

      await updater.check(app: app50, manual: true);
      expect(requests[1].query['channel'], 'beta');
      expect(requests[1].ifNoneMatch, isNull);
      expect(await env.store.getPref(AppUpdater.prefEtag), '"etag-2"');

      // Version bump on same channel invalidates stored ETag key.
      final app51 = DeviceAppInfo(
        packageName: 'com.yunzai.jiapu',
        versionName: '5.1.0',
        versionCode: 51,
        abis: const ['arm64-v8a'],
        cacheDir: env.dir.path,
      );
      await updater.check(app: app51, manual: true);
      expect(requests[2].ifNoneMatch, isNull);
      expect(await env.store.getPref(AppUpdater.prefEtag), '"etag-3"');

      // Empty ETag response clears stored cache.
      final appEmptyAbi = DeviceAppInfo(
        packageName: 'com.yunzai.jiapu',
        versionName: '5.1.0',
        versionCode: 51,
        abis: const [],
        cacheDir: env.dir.path,
      );
      await updater.check(app: appEmptyAbi, manual: true);
      expect(requests[3].query['arch'], 'any');
      expect(requests[3].ifNoneMatch, isNull);
      expect(await env.store.getPref(AppUpdater.prefEtag), isNull);
      expect(await env.store.getPref(AppUpdater.prefEtagKey), isNull);
      expect(await env.store.getPref(AppUpdater.prefCachedResponse), isNull);
    } finally {
      await server.close(force: true);
      await disposeTempStore(env.store, env.dir);
    }
  });

  test('throttle_and_ignored_version_are_bypassed_by_force_update', () async {
    final env = await openTempStore();
    var nextData = validReleaseJson(forceUpdate: false, versionCode: 51);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await sendJson(req.response, {
        'code': 0,
        'message': 'ok',
        'data': nextData,
      });
    });

    try {
      final updater = AppUpdater.forStore(
        UpdateConfig(
          baseUrl: 'http://127.0.0.1:${server.port}',
          allowHttp: true,
        ),
        env.store,
      );
      final app = DeviceAppInfo(
        packageName: 'com.yunzai.jiapu',
        versionName: '5.0.0',
        versionCode: 50,
        abis: const ['arm64-v8a'],
        cacheDir: env.dir.path,
      );
      final t0 = DateTime.utc(2026, 12, 25, 8, 0);

      expect(await updater.autoCheckEnabled(), isTrue);
      await updater.setAutoCheckEnabled(false);
      expect(await updater.autoCheckEnabled(), isFalse);
      await updater.setAutoCheckEnabled(true);
      expect(await updater.autoCheckEnabled(), isTrue);

      expect((await updater.check(app: app, manual: false, now: t0)).shouldPrompt, isTrue);

      await updater.markPrompted(t0);
      expect(
        (await updater.check(
          app: app,
          manual: false,
          now: t0.add(const Duration(hours: 11, minutes: 59)),
        ))
            .shouldPrompt,
        isFalse,
      );
      expect(
        (await updater.check(
          app: app,
          manual: true,
          now: t0.add(const Duration(hours: 11, minutes: 59)),
        ))
            .shouldPrompt,
        isTrue,
      );
      expect(
        (await updater.check(
          app: app,
          manual: false,
          now: t0.add(const Duration(hours: 12)),
        ))
            .shouldPrompt,
        isTrue,
      );

      await updater.ignoreVersion(51);
      expect(
        (await updater.check(
          app: app,
          manual: false,
          now: t0.add(const Duration(hours: 24)),
        ))
            .shouldPrompt,
        isFalse,
      );
      expect(
        (await updater.check(
          app: app,
          manual: true,
          now: t0.add(const Duration(hours: 24)),
        ))
            .shouldPrompt,
        isTrue,
      );

      // Force update bypasses both 12h throttle and ignoredCode.
      nextData = validReleaseJson(forceUpdate: true, versionCode: 51);
      expect(
        (await updater.check(
          app: app,
          manual: false,
          now: t0.add(const Duration(minutes: 1)),
        ))
            .shouldPrompt,
        isTrue,
      );

      // No update never prompts, even on manual check.
      nextData = {'hasUpdate': false, 'channel': 'stable'};
      expect(
        (await updater.check(app: app, manual: true, now: t0)).shouldPrompt,
        isFalse,
      );
    } finally {
      await server.close(force: true);
      await disposeTempStore(env.store, env.dir);
    }
  });

  test('release_mode_rejects_http_base_url_and_redirect_downgrade', () async {
    final env = await openTempStore();
    var hitCount = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      hitCount++;
      req.response.statusCode = HttpStatus.ok;
      await req.response.close();
    });

    try {
      expect(UpdateConfig.fromEnvironment(isRelease: true).allowHttp, isFalse);

      final app = DeviceAppInfo(
        packageName: 'com.yunzai.jiapu',
        versionName: '5.0.0',
        versionCode: 50,
        abis: const ['arm64-v8a'],
        cacheDir: env.dir.path,
      );
      final releaseInfo = UpdateReleaseInfo.fromJson(validReleaseJson());

      final httpInRelease = AppUpdater.forStore(
        UpdateConfig(
          baseUrl: 'http://127.0.0.1:${server.port}',
          allowHttp: false,
        ),
        env.store,
      );
      await expectLater(
        () => httpInRelease.check(app: app, manual: true),
        throwsA(isA<UpdateException>()),
      );
      await expectLater(
        () => httpInRelease.downloadAndVerify(info: releaseInfo, cacheDir: env.dir),
        throwsA(isA<UpdateException>()),
      );
      expect(hitCount, 0);

      // Simulate HTTPS -> HTTP 307 downgrade without real TLS cert.
      final requestedUris = <Uri>[];
      HttpClient fakeRedirectClient() => _FakeRedirectHttpClient(
            requestedUris,
            location: 'http://127.0.0.1:${server.port}/evil.apk',
          );

      final httpsRelease = AppUpdater.forStore(
        const UpdateConfig(
          baseUrl: 'https://updates.example.com',
          allowHttp: false,
        ),
        env.store,
        clientFactory: fakeRedirectClient,
      );
      await expectLater(
        () => httpsRelease.downloadAndVerify(info: releaseInfo, cacheDir: env.dir),
        throwsA(isA<UpdateException>()),
      );
      expect(requestedUris.length, 1);
      expect(requestedUris.single.scheme, 'https');
      expect(hitCount, 0);

      requestedUris.clear();
      await expectLater(
        () => httpsRelease.check(app: app, manual: true),
        throwsA(isA<UpdateException>()),
      );
      expect(requestedUris.length, 1);
      expect(hitCount, 0);

      // Even with allowHttp == true, HTTPS -> HTTP downgrade must be rejected.
      requestedUris.clear();
      final httpsAllowHttp = AppUpdater.forStore(
        const UpdateConfig(
          baseUrl: 'https://updates.example.com',
          allowHttp: true,
        ),
        env.store,
        clientFactory: fakeRedirectClient,
      );
      await expectLater(
        () => httpsAllowHttp.downloadAndVerify(info: releaseInfo, cacheDir: env.dir),
        throwsA(isA<UpdateException>()),
      );
      expect(requestedUris.length, 1);
      expect(hitCount, 0);
    } finally {
      await server.close(force: true);
      await disposeTempStore(env.store, env.dir);
    }
  });

  test(
    'download_supports_307_redirect_range_206_resume_200_truncate_416_reset_and_sha256_verify',
    () async {
      final env = await openTempStore();
      final payload = makePayload(65536);
      final expectedSha = sha256Hex(payload);
      final updatesDir = Directory('${env.dir.path}${Platform.pathSeparator}updates')
        ..createSync(recursive: true);
      final finalApk =
          File('${updatesDir.path}${Platform.pathSeparator}release-10-51.apk');
      final partFile = File('${finalApk.path}.part');

      var mode = 'redirect_206';
      var serverHits = 0;
      var redirectRangeHeader = '';
      var cdnRangeHeader = '';
      var hadExtraHeaderOnHop = false;
      var saw416 = false;
      var loopHits = 0;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        serverHits++;
        if (req.headers.value('x-should-not-exist') != null) {
          hadExtraHeaderOnHop = true;
        }
        if (mode == 'redirect_206') {
          if (req.uri.path == '/api/public/downloads/10') {
            redirectRangeHeader = req.headers.value(HttpHeaders.rangeHeader) ?? '';
            req.response.statusCode = HttpStatus.temporaryRedirect;
            req.response.headers.set(HttpHeaders.locationHeader, '/cdn/app.apk');
            await req.response.close();
            return;
          }
          if (req.uri.path == '/cdn/app.apk') {
            cdnRangeHeader = req.headers.value(HttpHeaders.rangeHeader) ?? '';
            const start = 16384;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${payload.length - 1}/${payload.length}',
            );
            req.response.contentLength = payload.length - start;
            req.response.add(payload.sublist(start));
            await req.response.close();
            return;
          }
        }
        if (mode == 'full_200') {
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
          return;
        }
        if (mode == 'reset_416') {
          if (!saw416 && req.headers.value(HttpHeaders.rangeHeader) != null) {
            saw416 = true;
            req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
          return;
        }
        if (mode == 'bad_sha') {
          final corrupted = Uint8List.fromList(payload);
          corrupted[0] ^= 0xFF;
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = corrupted.length;
          req.response.add(corrupted);
          await req.response.close();
          return;
        }
        if (mode == 'slow_cancel') {
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = payload.length;
          const chunkSize = 8192;
          for (var offset = 0; offset < payload.length; offset += chunkSize) {
            final end = (offset + chunkSize).clamp(0, payload.length);
            req.response.add(payload.sublist(offset, end));
            await req.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          await req.response.close();
          return;
        }
        if (mode == 'bad_206_start') {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-99/${payload.length}',
          );
          req.response.add(payload.sublist(0, 100));
          await req.response.close();
          return;
        }
        if (mode == 'redirect_loop') {
          loopHits++;
          req.response.statusCode = HttpStatus.temporaryRedirect;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            '/api/public/downloads/10?hop=$loopHits',
          );
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      try {
        final updater = AppUpdater.forStore(
          UpdateConfig(
            baseUrl: 'http://127.0.0.1:${server.port}',
            allowHttp: true,
          ),
          env.store,
        );
        final info = UpdateReleaseInfo.fromJson(validReleaseJson(
          releaseId: 10,
          versionCode: 51,
          fileSize: payload.length,
          sha: expectedSha,
        ));

        // A. 307 redirect preserves Range and resumes via 206.
        partFile.writeAsBytesSync(payload.sublist(0, 16384));
        final progressA = <(int, int)>[];
        final downloadedA = await updater.downloadAndVerify(
          info: info,
          cacheDir: env.dir,
          onProgress: (r, t) => progressA.add((r, t)),
        );
        expect(redirectRangeHeader, 'bytes=16384-');
        expect(cdnRangeHeader, 'bytes=16384-');
        expect(hadExtraHeaderOnHop, isFalse);
        expect(downloadedA.path, finalApk.path);
        expect(partFile.existsSync(), isFalse);
        expect(finalApk.readAsBytesSync(), payload);
        expect(progressA.last, (payload.length, payload.length));

        // B. Already-verified cached APK returns immediately with zero HTTP calls.
        final hitsBeforeCache = serverHits;
        final progressB = <(int, int)>[];
        final cached = await updater.downloadAndVerify(
          info: info,
          cacheDir: env.dir,
          onProgress: (r, t) => progressB.add((r, t)),
        );
        expect(cached.path, finalApk.path);
        expect(serverHits, hitsBeforeCache);
        expect(progressB, [(payload.length, payload.length)]);

        // Corrupted cached APK is deleted and re-downloaded.
        final corruptedCache = Uint8List.fromList(payload);
        corruptedCache[10] ^= 0x01;
        finalApk.writeAsBytesSync(corruptedCache);
        mode = 'full_200';
        await updater.downloadAndVerify(info: info, cacheDir: env.dir);
        expect(serverHits, greaterThan(hitsBeforeCache));
        expect(finalApk.readAsBytesSync(), payload);

        // C. 200 OK truncates existing .part so content is never doubled.
        finalApk.deleteSync();
        partFile.writeAsBytesSync(List<int>.filled(10000, 0xAA));
        mode = 'full_200';
        await updater.downloadAndVerify(info: info, cacheDir: env.dir);
        expect(finalApk.readAsBytesSync(), payload);

        // D. 416 deletes stale .part and retries full download once.
        finalApk.deleteSync();
        partFile.writeAsBytesSync(List<int>.filled(payload.length + 500, 0xBB));
        mode = 'reset_416';
        await updater.downloadAndVerify(info: info, cacheDir: env.dir);
        expect(saw416, isTrue);
        expect(finalApk.readAsBytesSync(), payload);

        // E. SHA-256 mismatch deletes corrupted file and throws.
        finalApk.deleteSync();
        mode = 'bad_sha';
        await expectLater(
          () => updater.downloadAndVerify(info: info, cacheDir: env.dir),
          throwsA(isA<UpdateException>()),
        );
        expect(finalApk.existsSync(), isFalse);
        expect(partFile.existsSync(), isFalse);

        // F. Cancel closes file handle cleanly and preserves .part.
        mode = 'slow_cancel';
        final token = CancelToken();
        await expectLater(
          () => updater.downloadAndVerify(
            info: info,
            cacheDir: env.dir,
            cancel: token,
            onProgress: (r, t) {
              if (r >= 8192) token.cancel();
            },
          ),
          throwsA(isA<UpdateCancelled>()),
        );
        expect(finalApk.existsSync(), isFalse);
        expect(partFile.existsSync(), isTrue);
        final partialLen = partFile.lengthSync();
        expect(partialLen, greaterThan(0));
        expect(partialLen, lessThan(payload.length));
        // Confirm handle is released on Windows by deleting cleanly.
        partFile.deleteSync();

        // G. 206 mismatched Content-Range start throws UpdateException.
        partFile.writeAsBytesSync(payload.sublist(0, 100));
        mode = 'bad_206_start';
        await expectLater(
          () => updater.downloadAndVerify(info: info, cacheDir: env.dir),
          throwsA(isA<UpdateException>()),
        );
        partFile.deleteSync();

        // H. Redirect loop stops after max 5 hops (6 requests total).
        mode = 'redirect_loop';
        loopHits = 0;
        await expectLater(
          () => updater.downloadAndVerify(info: info, cacheDir: env.dir),
          throwsA(isA<UpdateException>()),
        );
        expect(loopHits, 6);
      } finally {
        await server.close(force: true);
        await disposeTempStore(env.store, env.dir);
      }
    },
  );

  test('cleanup_removes_old_apk_and_part_files_only', () async {
    final env = await openTempStore();
    try {
      final updatesDir = Directory('${env.dir.path}${Platform.pathSeparator}updates')
        ..createSync(recursive: true);
      final oldApk = File('${updatesDir.path}${Platform.pathSeparator}release-9-50.apk')
        ..writeAsStringSync('old');
      final oldPart = File('${updatesDir.path}${Platform.pathSeparator}release-9-50.apk.part')
        ..writeAsStringSync('oldp');
      final keepApk = File('${updatesDir.path}${Platform.pathSeparator}release-10-51.apk')
        ..writeAsStringSync('keep');
      final keepPart =
          File('${updatesDir.path}${Platform.pathSeparator}release-10-51.apk.part')
            ..writeAsStringSync('keepp');
      final junk = File('${updatesDir.path}${Platform.pathSeparator}misc.tmp')
        ..writeAsStringSync('junk');
      final outside = File('${env.dir.path}${Platform.pathSeparator}keep-me.txt')
        ..writeAsStringSync('outside');

      final updater = AppUpdater.forStore(
        const UpdateConfig(baseUrl: ''),
        env.store,
      );

      await updater.cleanupStaleFiles(env.dir, keepReleaseId: 10);
      expect(keepApk.existsSync(), isTrue);
      expect(keepPart.existsSync(), isTrue);
      expect(oldApk.existsSync(), isFalse);
      expect(oldPart.existsSync(), isFalse);
      expect(junk.existsSync(), isFalse);
      expect(outside.existsSync(), isTrue);

      await updater.cleanupStaleFiles(env.dir);
      expect(keepApk.existsSync(), isFalse);
      expect(keepPart.existsSync(), isFalse);
      expect(outside.existsSync(), isTrue);
    } finally {
      await disposeTempStore(env.store, env.dir);
    }
  });

  test('fromJson_rejects_invalid_update_metadata', () {
    expect(
      () => UpdateReleaseInfo.fromJson(validReleaseJson(releaseId: 0)),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => UpdateReleaseInfo.fromJson(validReleaseJson(versionCode: 0)),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => UpdateReleaseInfo.fromJson(
        validReleaseJson(downloadPath: 'https://evil.example.com/a.apk'),
      ),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => UpdateReleaseInfo.fromJson(validReleaseJson(sha: 'not-a-sha256')),
      throwsA(isA<UpdateException>()),
    );
  });

  test('download_cancel_aborts_stalled_stream_immediately_and_preserves_part',
      () async {
    final env = await openTempStore();
    final payload = makePayload(32768);
    final expectedSha = sha256Hex(payload);
    final releaseStream = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = HttpStatus.ok;
      req.response.bufferOutput = false;
      req.response.contentLength = payload.length;
      req.response.add(payload.sublist(0, 8192));
      await req.response.flush();
      // Stall mid-stream until test finishes.
      await releaseStream.future;
      try {
        await req.response.close();
      } catch (_) {}
    });

    try {
      final updater = AppUpdater.forStore(
        UpdateConfig(
          baseUrl: 'http://127.0.0.1:${server.port}',
          allowHttp: true,
        ),
        env.store,
      );
      final info = UpdateReleaseInfo.fromJson(validReleaseJson(
        releaseId: 20,
        versionCode: 60,
        fileSize: payload.length,
        sha: expectedSha,
        downloadPath: '/api/public/downloads/20',
      ));
      final token = CancelToken();
      final sw = Stopwatch()..start();

      await expectLater(
        () => updater.downloadAndVerify(
          info: info,
          cacheDir: env.dir,
          cancel: token,
          idleTimeout: const Duration(seconds: 30),
          onProgress: (r, t) {
            if (r >= 8192) {
              // Cancel slightly after stream stalls waiting for the next chunk.
              Future<void>.delayed(
                const Duration(milliseconds: 50),
                token.cancel,
              );
            }
          },
        ),
        throwsA(isA<UpdateCancelled>()),
      );
      sw.stop();

      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
      final partFile = File(
        '${env.dir.path}${Platform.pathSeparator}updates${Platform.pathSeparator}release-20-60.apk.part',
      );
      final finalFile = File(
        '${env.dir.path}${Platform.pathSeparator}updates${Platform.pathSeparator}release-20-60.apk',
      );
      expect(finalFile.existsSync(), isFalse);
      expect(partFile.existsSync(), isTrue);
      expect(partFile.lengthSync(), 8192);
      // Confirm Windows file handle is released immediately.
      partFile.deleteSync();
    } finally {
      if (!releaseStream.isCompleted) releaseStream.complete();
      await server.close(force: true);
      await disposeTempStore(env.store, env.dir);
    }
  });

  test('download_idle_timeout_throws_and_releases_file_handle', () async {
    final env = await openTempStore();
    final payload = makePayload(32768);
    final expectedSha = sha256Hex(payload);
    final releaseStream = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = HttpStatus.ok;
      req.response.bufferOutput = false;
      req.response.contentLength = payload.length;
      req.response.add(payload.sublist(0, 4096));
      await req.response.flush();
      await releaseStream.future;
      try {
        await req.response.close();
      } catch (_) {}
    });

    try {
      final updater = AppUpdater.forStore(
        UpdateConfig(
          baseUrl: 'http://127.0.0.1:${server.port}',
          allowHttp: true,
        ),
        env.store,
      );
      final info = UpdateReleaseInfo.fromJson(validReleaseJson(
        releaseId: 21,
        versionCode: 61,
        fileSize: payload.length,
        sha: expectedSha,
        downloadPath: '/api/public/downloads/21',
      ));
      final sw = Stopwatch()..start();

      await expectLater(
        () => updater.downloadAndVerify(
          info: info,
          cacheDir: env.dir,
          idleTimeout: const Duration(milliseconds: 150),
        ),
        throwsA(isA<UpdateException>()),
      );
      sw.stop();

      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
      final partFile = File(
        '${env.dir.path}${Platform.pathSeparator}updates${Platform.pathSeparator}release-21-61.apk.part',
      );
      final finalFile = File(
        '${env.dir.path}${Platform.pathSeparator}updates${Platform.pathSeparator}release-21-61.apk',
      );
      expect(finalFile.existsSync(), isFalse);
      expect(partFile.existsSync(), isTrue);
      expect(partFile.lengthSync(), 4096);
      // Confirm Windows file handle is released cleanly.
      partFile.deleteSync();
    } finally {
      if (!releaseStream.isCompleted) releaseStream.complete();
      await server.close(force: true);
      await disposeTempStore(env.store, env.dir);
    }
  });
}

class _FakeRedirectHttpClient implements HttpClient {
  final List<Uri> requestedUris;
  final String location;

  _FakeRedirectHttpClient(this.requestedUris, {required this.location});

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requestedUris.add(url);
    return _FakeRedirectRequest(location);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRedirectRequest implements HttpClientRequest {
  final String location;
  @override
  bool followRedirects = true;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  _FakeRedirectRequest(this.location);

  @override
  Future<HttpClientResponse> close() async => _FakeRedirectResponse(location);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRedirectResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final String location;
  @override
  final HttpHeaders headers;

  _FakeRedirectResponse(this.location)
      : headers = _FakeHttpHeaders({HttpHeaders.locationHeader: location});

  @override
  int get statusCode => HttpStatus.temporaryRedirect;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      const Stream<List<int>>.empty().listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, String> _values;
  _FakeHttpHeaders([Map<String, String>? initial])
      : _values = {
          if (initial != null)
            for (final e in initial.entries) e.key.toLowerCase(): e.value,
        };

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => _values[name.toLowerCase()];

  @override
  List<String>? operator [](String name) {
    final v = _values[name.toLowerCase()];
    return v == null ? null : [v];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
