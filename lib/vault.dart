import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:isolate';
import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as digest;
import 'book.dart';

Future<Uint8List> protect(String data, String password) =>
    Isolate.run(() async {
      final cipher = AesGcm.with256bits();
      final salt = cipher.newNonce();
      final key = await derive(password, salt);
      final box = await cipher.encrypt(utf8.encode(data), secretKey: key);
      return Uint8List.fromList(
          [...ascii.encode('JP02'), ...salt, ...box.concatenation()]);
    });
Future<SecretKey> derive(String password, List<int> salt) =>
    Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 600000, bits: 256)
        .deriveKeyFromPassword(password: password, nonce: salt);
Future<String> unlock(Uint8List bytes, String password) =>
    Isolate.run(() async {
      if (bytes.length < 45 || ascii.decode(bytes.take(4).toList()) != 'JP02')
        throw const FormatException('文件格式不符');
      final box = SecretBox.fromConcatenation(bytes.sublist(16),
          nonceLength: 12, macLength: 16);
      return utf8.decode(await AesGcm.with256bits().decrypt(box,
          secretKey: await derive(password, bytes.sublist(4, 16))));
    });

class PhotoReport {
  final Set<String> unused = {};
  int files = 0, bytes = 0, missing = 0, corrupt = 0;
  bool get intact => missing == 0 && corrupt == 0;
  String get summary =>
      '独立照片文件 $files 个，共 ${(bytes / 1048576).toStringAsFixed(2)} MB。\n缺失 $missing 个，内容校验失败 $corrupt 个。\n超过 7 天且未被引用的文件 ${unused.length} 个。';
}

class MediaFiles {
  final String root;
  MediaFiles(this.root);
  Future<PhotoReport> inspect(Stream<String> snapshots) async {
    final report = PhotoReport();
    final needed = <String>{};
    final ref = RegExp(r'media:([a-f0-9]{64})');
    await for (final raw in snapshots) {
      final root = jsonDecode(raw);
      if (root['books'] is! List) throw const FormatException('快照不完整，无法检查');
      needed.addAll(ref.allMatches(raw).map((x) => x[1]!));
    }
    final folder = Directory(root);
    if (await folder.exists()) {
      final cutoff = DateTime.now().subtract(const Duration(days: 7));
      await for (final f in folder.list(followLinks: false)) {
        if (f is! File) continue;
        final id = f.uri.pathSegments.last;
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) continue;
        final stat = await f.stat();
        report.files++;
        report.bytes += stat.size;
        final used = needed.remove(id);
        if ((await digest.sha256.bind(f.openRead()).first).toString() != id) {
          report.corrupt++;
          continue;
        }
        if (!used && stat.modified.isBefore(cutoff)) report.unused.add(id);
      }
    }
    report.missing = needed.length;
    return report;
  }

  Future<int> clean(Stream<String> snapshots, Set<String> approved) async {
    final fresh = await inspect(snapshots);
    if (!fresh.intact) throw const FormatException('照片检查异常，未清理');
    int count = 0;
    for (final id in fresh.unused.intersection(approved)) {
      final file = File('$root/$id');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) continue;
      await file.delete();
      count++;
    }
    return count;
  }

  File? fileForRef(String? value) {
    final id = mediaRefId(value);
    return id == null ? null : File('$root/$id');
  }

  Future<String> externalizeValue(String value) async {
    if (value.isEmpty || isMediaRef(value)) return value;
    final bytes = base64Decode(value);
    final id = digest.sha256.convert(bytes).toString();
    final file = File('$root/$id');
    if (!await file.exists()) {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.${uid()}');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
    }
    return 'media:$id';
  }

  Future<void> externalizeLibrary(Library lib) async {
    for (final b in lib.books) {
      for (final p in [...b.people, ...b.trash]) {
        final avatar = p.info['avatar'];
        if (avatar != null && avatar.isNotEmpty && !isMediaRef(avatar)) {
          p.info['avatar'] = await externalizeValue(avatar);
        }
      }
      for (final key in [
        'archive:家族相册',
        'archive:墓葬档案',
        ...b.meta.keys.where((k) => k.startsWith('archive:个人相册:'))
      ]) {
        final raw = b.meta[key];
        if (raw == null || raw.isEmpty) continue;
        final photos = jsonDecode(raw) as List;
        var modified = false;
        for (final item in photos) {
          if (item is Map) {
            final img = item['image'];
            if (img is String && img.isNotEmpty && !isMediaRef(img)) {
              item['image'] = await externalizeValue(img);
              modified = true;
            }
          }
        }
        if (modified) b.meta[key] = jsonEncode(photos);
      }
    }
  }

  Future<String> transform(String data, bool reading) async {
    final raw = jsonDecode(data);
    Future<void> handle(Map m, String k) async {
      final value = m[k];
      if (value is! String || value.isEmpty) return;
      if (reading) {
        if (!value.startsWith('media:')) return;
        final id = value.substring(6);
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(id))
          throw const FormatException('照片编号异常');
        final bytes = await File('$root/$id').readAsBytes();
        if (digest.sha256.convert(bytes).toString() != id)
          throw const FormatException('照片损坏');
        m[k] = base64Encode(bytes);
      } else {
        m[k] = await externalizeValue(value);
      }
    }

    for (final b in raw['books']) {
      for (final p in b['people']) {
        await handle(p['info'], 'avatar');
      }
      final meta = b['meta'] as Map<String, dynamic>;
      for (final key in [
        'archive:家族相册',
        'archive:墓葬档案',
        ...meta.keys.where((k) => k.startsWith('archive:个人相册:'))
      ]) {
        if (meta[key] != null) {
          final photos = jsonDecode(meta[key]);
          for (final x in photos) {
            await handle(x, 'image');
          }
          meta[key] = jsonEncode(photos);
        }
      }
    }
    return jsonEncode(raw);
  }
}
