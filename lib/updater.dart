import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'storage.dart';

const String _envUpdateBaseUrl = String.fromEnvironment('UPDATE_BASE_URL');
const String _envUpdateAppSlug =
    String.fromEnvironment('UPDATE_APP_SLUG', defaultValue: 'jiapu');
const bool _envAllowHttpUpdate = bool.fromEnvironment('ALLOW_HTTP_UPDATE');

final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');
final RegExp _contentRangePattern =
    RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$', caseSensitive: false);
final RegExp _trailingSlashPattern = RegExp(r'/+$');
final RegExp _pathSplitPattern = RegExp(r'[\\/]');

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => message;
}

class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

class CancelToken {
  bool _cancelled = false;
  final Set<void Function()> _listeners = {};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  void _addListener(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void _removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

class UpdateConfig {
  final String baseUrl;
  final String slug;
  final bool allowHttp;

  const UpdateConfig({
    required this.baseUrl,
    this.slug = 'jiapu',
    this.allowHttp = false,
  });

  bool get enabled => baseUrl.trim().isNotEmpty && slug.trim().isNotEmpty;

  Uri validatedBaseUri() {
    final trimmed = baseUrl.trim().replaceFirst(_trailingSlashPattern, '');
    if (trimmed.isEmpty) {
      throw const UpdateException('未配置更新服务地址');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const UpdateException('更新服务地址无效');
    }
    _validateUri(uri, allowHttp: allowHttp);
    return uri;
  }

  static UpdateConfig fromEnvironment({bool? isRelease}) => UpdateConfig(
        baseUrl: _envUpdateBaseUrl,
        slug: _envUpdateAppSlug,
        allowHttp: _envAllowHttpUpdate || !(isRelease ?? kReleaseMode),
      );
}

class DeviceAppInfo {
  final String packageName;
  final String versionName;
  final int versionCode;
  final List<String> abis;
  final String cacheDir;

  const DeviceAppInfo({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.abis,
    required this.cacheDir,
  });

  factory DeviceAppInfo.fromMap(Map<Object?, Object?> map) {
    final rawAbis = map['abis'];
    final abis = <String>[
      if (rawAbis is List)
        for (final item in rawAbis)
          if (item != null && item.toString().trim().isNotEmpty)
            item.toString().trim(),
    ];
    final rawVersionCode = map['versionCode'];
    final versionCode = rawVersionCode is num
        ? rawVersionCode.toInt()
        : int.tryParse(rawVersionCode?.toString() ?? '') ?? 0;
    return DeviceAppInfo(
      packageName: map['packageName']?.toString() ?? '',
      versionName: map['versionName']?.toString() ?? '',
      versionCode: versionCode,
      abis: abis,
      cacheDir: map['cacheDir']?.toString() ?? '',
    );
  }
}

class UpdateReleaseInfo {
  final bool hasUpdate;
  final bool forceUpdate;
  final String channel;
  final String? latestVersion;
  final int? versionCode;
  final int? minSupportedCode;
  final String? platform;
  final String? arch;
  final int? releaseId;
  final String? fileName;
  final int fileSize;
  final String sha256;
  final String changelog;
  final String? downloadPath;
  final DateTime? publishedAt;

  const UpdateReleaseInfo({
    required this.hasUpdate,
    this.forceUpdate = false,
    this.channel = 'stable',
    this.latestVersion,
    this.versionCode,
    this.minSupportedCode,
    this.platform,
    this.arch,
    this.releaseId,
    this.fileName,
    this.fileSize = 0,
    this.sha256 = '',
    this.changelog = '',
    this.downloadPath,
    this.publishedAt,
  });

  factory UpdateReleaseInfo.fromJson(Map<String, dynamic> json) {
    final rawPublished = json['publishedAt'];
    final info = UpdateReleaseInfo(
      hasUpdate: json['hasUpdate'] == true,
      forceUpdate: json['forceUpdate'] == true,
      channel: json['channel'] is String ? json['channel'] as String : 'stable',
      latestVersion: json['latestVersion'] as String?,
      versionCode: (json['versionCode'] as num?)?.toInt(),
      minSupportedCode: (json['minSupportedCode'] as num?)?.toInt(),
      platform: json['platform'] as String?,
      arch: json['arch'] as String?,
      releaseId: (json['releaseId'] as num?)?.toInt(),
      fileName: json['fileName'] as String?,
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      sha256: json['sha256'] is String ? (json['sha256'] as String).trim() : '',
      changelog: json['changelog'] is String ? json['changelog'] as String : '',
      downloadPath: json['downloadPath'] as String?,
      publishedAt: rawPublished is String && rawPublished.isNotEmpty
          ? DateTime.tryParse(rawPublished)
          : null,
    );
    if (info.hasUpdate) {
      _validateDownloadable(info);
    }
    return info;
  }
}

class UpdateCheckOutcome {
  final UpdateReleaseInfo info;
  final bool fromCache304;
  final bool shouldPrompt;

  const UpdateCheckOutcome({
    required this.info,
    required this.fromCache304,
    required this.shouldPrompt,
  });
}

class AppUpdater {
  static const String prefAutoCheck = 'update.autoCheck';
  static const String prefChannel = 'update.channel';
  static const String prefIgnoredCode = 'update.ignoredCode';
  static const String prefLastPromptAt = 'update.lastPromptAt';
  static const String prefEtag = 'update.etag';
  static const String prefEtagKey = 'update.etagKey';
  static const String prefCachedResponse = 'update.cachedResponse';

  static const Duration promptThrottle = Duration(hours: 12);
  static const Duration defaultIdleTimeout = Duration(seconds: 30);
  static const Duration _requestTimeout = Duration(seconds: 8);
  static const int _maxRedirects = 5;

  final UpdateConfig config;
  final Future<String?> Function(String key) getPref;
  final Future<void> Function(String key, String? value) setPref;
  final HttpClient Function() _clientFactory;

  AppUpdater({
    required this.config,
    required this.getPref,
    required this.setPref,
    HttpClient Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? HttpClient.new;

  factory AppUpdater.forStore(
    UpdateConfig config,
    LocalStore store, {
    HttpClient Function()? clientFactory,
  }) =>
      AppUpdater(
        config: config,
        getPref: store.getPref,
        setPref: store.setPref,
        clientFactory: clientFactory,
      );

  Future<bool> autoCheckEnabled() async =>
      (await getPref(prefAutoCheck)) != '0';

  Future<void> setAutoCheckEnabled(bool on) =>
      setPref(prefAutoCheck, on ? '1' : '0');

  Future<String> channel() async =>
      (await getPref(prefChannel)) == 'beta' ? 'beta' : 'stable';

  Future<void> setChannel(String channel) async {
    if (channel != 'stable' && channel != 'beta') {
      throw const UpdateException('无效的更新渠道');
    }
    await setPref(prefChannel, channel);
    await _clearEtagCache();
  }

  Future<void> ignoreVersion(int versionCode) =>
      setPref(prefIgnoredCode, versionCode.toString());

  Future<void> markPrompted(DateTime now) =>
      setPref(prefLastPromptAt, now.millisecondsSinceEpoch.toString());

  Future<void> _clearEtagCache() async {
    await setPref(prefEtag, null);
    await setPref(prefEtagKey, null);
    await setPref(prefCachedResponse, null);
  }

  Future<UpdateCheckOutcome> check({
    required DeviceAppInfo app,
    required bool manual,
    DateTime? now,
  }) async {
    final baseUri = config.validatedBaseUri();
    final slug = config.slug.trim();
    if (slug.isEmpty) {
      throw const UpdateException('未配置应用标识');
    }

    final ch = await channel();
    final cleanedAbis = app.abis
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final archParam = cleanedAbis.isEmpty ? 'any' : cleanedAbis.join(',');
    final etagKey = '$ch:${app.versionCode}:$archParam';
    final initialUri = baseUri.replace(
      path:
          '${baseUri.path}/api/public/software/${Uri.encodeComponent(slug)}/check-update',
      queryParameters: {
        'platform': 'android',
        'arch': archParam,
        'versionCode': '${app.versionCode}',
        'channel': ch,
      },
    );

    final storedKey = await getPref(prefEtagKey);
    final storedEtag = await getPref(prefEtag);
    final storedBody = await getPref(prefCachedResponse);
    final canUseEtag = storedKey == etagKey &&
        storedEtag != null &&
        storedEtag.isNotEmpty &&
        storedBody != null &&
        storedBody.isNotEmpty;

    final client = _clientFactory();
    client.connectionTimeout = _requestTimeout;

    late final UpdateReleaseInfo info;
    var fromCache304 = false;

    try {
      var currentUri = initialUri;
      for (var hop = 0; ; hop++) {
        final req = await client.getUrl(currentUri).timeout(_requestTimeout);
        req.followRedirects = false;
        final sentIfNoneMatch =
            canUseEtag && currentUri.origin == initialUri.origin;
        if (sentIfNoneMatch) {
          req.headers.set(HttpHeaders.ifNoneMatchHeader, storedEtag);
        }
        final res = await req.close().timeout(_requestTimeout);

        if (_isRedirectStatus(res.statusCode)) {
          await _drainQuietly(res);
          currentUri = _nextRedirectUri(
            res,
            currentUri: currentUri,
            hop: hop,
            allowHttp: config.allowHttp,
          );
          continue;
        }

        if (res.statusCode == HttpStatus.notModified) {
          await _drainQuietly(res);
          if (!sentIfNoneMatch) {
            throw const UpdateException('更新缓存无效，请重试');
          }
          try {
            final decoded = jsonDecode(storedBody);
            if (decoded is! Map<String, dynamic>) {
              throw const UpdateException('更新缓存格式无效');
            }
            info = UpdateReleaseInfo.fromJson(decoded);
            fromCache304 = true;
          } catch (_) {
            await _clearEtagCache();
            throw const UpdateException('更新缓存无效，请重试');
          }
          break;
        }

        if (res.statusCode != HttpStatus.ok) {
          await _drainQuietly(res);
          throw UpdateException('检查更新失败 (HTTP ${res.statusCode})');
        }

        final bodyText =
            await utf8.decoder.bind(res).join().timeout(_requestTimeout);
        final dynamic decoded;
        try {
          decoded = jsonDecode(bodyText);
        } on FormatException {
          throw const UpdateException('更新服务响应格式无效');
        }
        if (decoded is! Map<String, dynamic>) {
          throw const UpdateException('更新服务响应格式无效');
        }
        if (decoded['code'] != 0) {
          final msg = decoded['message']?.toString();
          throw UpdateException(
            msg != null && msg.isNotEmpty ? msg : '检查更新失败',
          );
        }
        final data = decoded['data'];
        if (data is! Map<String, dynamic>) {
          throw const UpdateException('更新服务响应缺少数据');
        }
        info = UpdateReleaseInfo.fromJson(data);

        final etagValues = res.headers[HttpHeaders.etagHeader];
        final etag = (etagValues != null && etagValues.isNotEmpty)
            ? etagValues.first.trim()
            : null;
        if (etag != null && etag.isNotEmpty) {
          await setPref(prefEtag, etag);
          await setPref(prefEtagKey, etagKey);
          await setPref(prefCachedResponse, jsonEncode(data));
        } else {
          await _clearEtagCache();
        }
        break;
      }
    } finally {
      client.close(force: true);
    }

    if (app.cacheDir.isNotEmpty) {
      try {
        await cleanupStaleFiles(
          Directory(app.cacheDir),
          keepReleaseId: info.releaseId,
        );
      } catch (_) {}
    }

    final currentTime = now ?? DateTime.now();
    final ignoredCode = int.tryParse((await getPref(prefIgnoredCode)) ?? '');
    final lastPromptMs = int.tryParse((await getPref(prefLastPromptAt)) ?? '');
    final lastPromptAt = lastPromptMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastPromptMs);

    final bool shouldPrompt;
    if (!info.hasUpdate) {
      shouldPrompt = false;
    } else if (manual || info.forceUpdate) {
      shouldPrompt = true;
    } else if (ignoredCode != null && ignoredCode == info.versionCode) {
      shouldPrompt = false;
    } else if (lastPromptAt != null &&
        !currentTime.isBefore(lastPromptAt) &&
        currentTime.difference(lastPromptAt) < promptThrottle) {
      shouldPrompt = false;
    } else {
      shouldPrompt = true;
    }

    return UpdateCheckOutcome(
      info: info,
      fromCache304: fromCache304,
      shouldPrompt: shouldPrompt,
    );
  }

  Future<File> downloadAndVerify({
    required UpdateReleaseInfo info,
    required Directory cacheDir,
    void Function(int received, int total)? onProgress,
    CancelToken? cancel,
    Duration idleTimeout = defaultIdleTimeout,
  }) async {
    if (cancel?.isCancelled == true) {
      throw const UpdateCancelled();
    }
    final baseUri = config.validatedBaseUri();
    _validateDownloadable(info);

    final updatesDir =
        Directory('${cacheDir.path}${Platform.pathSeparator}updates');
    await updatesDir.create(recursive: true);

    final finalFile = File(
      '${updatesDir.path}${Platform.pathSeparator}release-${info.releaseId}-${info.versionCode}.apk',
    );
    final partFile = File('${finalFile.path}.part');
    final expectedSha = info.sha256.toLowerCase();

    if (await finalFile.exists()) {
      final cachedSha = await _sha256File(finalFile);
      if (cachedSha == expectedSha) {
        final len = await finalFile.length();
        onProgress?.call(len, len);
        return finalFile;
      }
      await finalFile.delete();
    }

    final initialUri = Uri.parse('${baseUri.toString()}${info.downloadPath!}');
    _validateUri(initialUri, allowHttp: config.allowHttp);

    var existingLen = await partFile.exists() ? await partFile.length() : 0;
    var retriedAfter416 = false;

    final client = _clientFactory();
    client.connectionTimeout = _requestTimeout;
    void abortClient() => client.close(force: true);
    cancel?._addListener(abortClient);

    try {
      var downloaded = false;
      while (!downloaded) {
        var currentUri = initialUri;
        for (var hop = 0; ; hop++) {
          if (cancel?.isCancelled == true) {
            throw const UpdateCancelled();
          }
          final req = await client.getUrl(currentUri).timeout(_requestTimeout);
          req.followRedirects = false;
          if (existingLen > 0) {
            req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingLen-');
          }
          final res = await req.close().timeout(_requestTimeout);

          if (_isRedirectStatus(res.statusCode)) {
            await _drainQuietly(res);
            currentUri = _nextRedirectUri(
              res,
              currentUri: currentUri,
              hop: hop,
              allowHttp: config.allowHttp,
            );
            continue;
          }

          if (res.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
            await _drainQuietly(res);
            if (existingLen > 0 && !retriedAfter416) {
              retriedAfter416 = true;
              if (await partFile.exists()) {
                await partFile.delete();
              }
              existingLen = 0;
              break;
            }
            throw const UpdateException('下载失败 (HTTP 416)');
          }

          if (res.statusCode == HttpStatus.partialContent) {
            final rangeHeader = res.headers.value(HttpHeaders.contentRangeHeader);
            final parsedRange = _parseContentRange(rangeHeader);
            if (parsedRange == null || parsedRange.start != existingLen) {
              await _drainQuietly(res);
              throw const UpdateException('断点续传响应范围不匹配');
            }
            final total = parsedRange.total ??
                (info.fileSize > 0 ? info.fileSize : 0);
            await _streamToFile(
              res,
              partFile,
              append: true,
              initialReceived: existingLen,
              total: total,
              idleTimeout: idleTimeout,
              client: client,
              onProgress: onProgress,
              cancel: cancel,
            );
            downloaded = true;
            break;
          }

          if (res.statusCode == HttpStatus.ok) {
            final total = res.contentLength > 0
                ? res.contentLength
                : (info.fileSize > 0 ? info.fileSize : 0);
            await _streamToFile(
              res,
              partFile,
              append: false,
              initialReceived: 0,
              total: total,
              idleTimeout: idleTimeout,
              client: client,
              onProgress: onProgress,
              cancel: cancel,
            );
            downloaded = true;
            break;
          }

          await _drainQuietly(res);
          throw UpdateException('下载失败 (HTTP ${res.statusCode})');
        }
      }
    } catch (_) {
      if (cancel?.isCancelled == true) {
        throw const UpdateCancelled();
      }
      rethrow;
    } finally {
      cancel?._removeListener(abortClient);
      client.close(force: true);
    }

    if (cancel?.isCancelled == true) {
      throw const UpdateCancelled();
    }

    final actualSha = await _sha256File(partFile);
    if (actualSha != expectedSha) {
      if (await partFile.exists()) {
        await partFile.delete();
      }
      throw const UpdateException('安装包校验失败，请重试');
    }

    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    return partFile.rename(finalFile.path);
  }

  Future<void> cleanupStaleFiles(
    Directory cacheDir, {
    int? keepReleaseId,
  }) async {
    final updatesDir =
        Directory('${cacheDir.path}${Platform.pathSeparator}updates');
    if (!await updatesDir.exists()) return;
    final keepPrefix =
        keepReleaseId == null ? null : 'release-$keepReleaseId-';
    await for (final entity in updatesDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.path.split(_pathSplitPattern).last;
      if (keepPrefix != null && name.startsWith(keepPrefix)) continue;
      try {
        await entity.delete();
      } catch (_) {}
    }
  }
}

void _validateUri(Uri uri, {required bool allowHttp, Uri? previous}) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') {
    throw const UpdateException('更新地址协议不受支持');
  }
  if (uri.host.isEmpty) {
    throw const UpdateException('更新服务地址无效');
  }
  if (!allowHttp && scheme != 'https') {
    throw const UpdateException('更新服务必须使用 HTTPS');
  }
  if (previous != null &&
      previous.scheme.toLowerCase() == 'https' &&
      scheme != 'https') {
    throw const UpdateException('拒绝从 HTTPS 降级到不安全连接');
  }
}

void _validateDownloadable(UpdateReleaseInfo info) {
  final releaseId = info.releaseId;
  final versionCode = info.versionCode;
  final downloadPath = info.downloadPath;
  if (!info.hasUpdate || releaseId == null || releaseId <= 0) {
    throw const UpdateException('无效的更新发布信息');
  }
  if (versionCode == null || versionCode <= 0) {
    throw const UpdateException('无效的版本号');
  }
  if (downloadPath == null ||
      !downloadPath.startsWith('/api/public/downloads/') ||
      downloadPath.contains('..') ||
      downloadPath.contains('://') ||
      downloadPath.contains('\\')) {
    throw const UpdateException('无效的下载地址');
  }
  if (!_sha256HexPattern.hasMatch(info.sha256)) {
    throw const UpdateException('无效的安装包校验值');
  }
}

bool _isRedirectStatus(int statusCode) =>
    statusCode == HttpStatus.movedPermanently ||
    statusCode == HttpStatus.found ||
    statusCode == HttpStatus.seeOther ||
    statusCode == HttpStatus.temporaryRedirect ||
    statusCode == HttpStatus.permanentRedirect;

Uri _nextRedirectUri(
  HttpClientResponse res, {
  required Uri currentUri,
  required int hop,
  required bool allowHttp,
}) {
  if (hop >= AppUpdater._maxRedirects) {
    throw const UpdateException('更新请求重定向次数过多');
  }
  final locations = res.headers[HttpHeaders.locationHeader];
  final location = (locations != null && locations.isNotEmpty)
      ? locations.first.trim()
      : null;
  if (location == null || location.isEmpty) {
    throw const UpdateException('更新请求重定向地址缺失');
  }
  final Uri nextUri;
  try {
    nextUri = currentUri.resolve(location);
  } on FormatException {
    throw const UpdateException('更新请求重定向地址格式无效');
  }
  _validateUri(nextUri, allowHttp: allowHttp, previous: currentUri);
  return nextUri;
}

({int start, int? total})? _parseContentRange(String? header) {
  if (header == null) return null;
  final match = _contentRangePattern.firstMatch(header.trim());
  if (match == null) return null;
  final start = int.tryParse(match.group(1)!);
  final end = int.tryParse(match.group(2)!);
  final totalRaw = match.group(3)!;
  if (start == null || end == null || end < start) return null;
  int? total;
  if (totalRaw != '*') {
    total = int.tryParse(totalRaw);
    if (total == null || total <= end) return null;
  }
  return (start: start, total: total);
}

Future<void> _streamToFile(
  HttpClientResponse res,
  File file, {
  required bool append,
  required int initialReceived,
  required int total,
  required Duration idleTimeout,
  required HttpClient client,
  void Function(int received, int total)? onProgress,
  CancelToken? cancel,
}) async {
  var received = initialReceived;
  final raf = await file.open(mode: append ? FileMode.append : FileMode.write);
  final done = Completer<void>();
  Timer? idleTimer;
  StreamSubscription<List<int>>? sub;
  Future<void>? subCancel;
  Future<void> activeWrite = Future<void>.value();
  var finishing = false;

  void fail(Object error, [StackTrace? stack]) {
    if (finishing) return;
    finishing = true;
    idleTimer?.cancel();
    if (sub != null) {
      subCancel ??= sub.cancel();
    }
    client.close(force: true);
    if (!done.isCompleted) {
      done.completeError(error, stack);
    }
  }

  void resetIdleTimer() {
    idleTimer?.cancel();
    idleTimer = Timer(idleTimeout, () {
      fail(const UpdateException('下载连接超时，请重试'));
    });
  }

  void onCancel() {
    fail(const UpdateCancelled());
  }

  cancel?._addListener(onCancel);
  try {
    if (cancel?.isCancelled == true) {
      throw const UpdateCancelled();
    }
    resetIdleTimer();
    sub = res.listen(
      (chunk) {
        if (finishing) return;
        if (cancel?.isCancelled == true) {
          fail(const UpdateCancelled());
          return;
        }
        idleTimer?.cancel();
        sub?.pause();
        activeWrite = raf.writeFrom(chunk).then((_) {
          if (finishing) return;
          if (cancel?.isCancelled == true) {
            fail(const UpdateCancelled());
            return;
          }
          received += chunk.length;
          try {
            onProgress?.call(received, total);
          } catch (e, s) {
            fail(e, s);
            return;
          }
          if (finishing) return;
          if (cancel?.isCancelled == true) {
            fail(const UpdateCancelled());
            return;
          }
          resetIdleTimer();
          sub?.resume();
        }, onError: (Object e, StackTrace s) {
          if (cancel?.isCancelled == true) {
            fail(const UpdateCancelled());
          } else {
            fail(e, s);
          }
        });
      },
      onError: (Object e, StackTrace s) {
        if (cancel?.isCancelled == true) {
          fail(const UpdateCancelled());
        } else {
          fail(e, s);
        }
      },
      onDone: () {
        if (finishing) return;
        finishing = true;
        idleTimer?.cancel();
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );

    await done.future;
    await activeWrite;
    if (cancel?.isCancelled == true) {
      throw const UpdateCancelled();
    }
    await raf.flush();
  } finally {
    idleTimer?.cancel();
    cancel?._removeListener(onCancel);
    if (sub != null) {
      subCancel ??= sub.cancel();
      await subCancel!.catchError((_) {});
    }
    await activeWrite.catchError((_) {});
    await raf.close();
  }
}

Future<String> _sha256File(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString().toLowerCase();
}

Future<void> _drainQuietly(HttpClientResponse res) async {
  try {
    await res.drain<void>().timeout(AppUpdater._requestTimeout);
  } catch (_) {}
}
