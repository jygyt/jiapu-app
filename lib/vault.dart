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

class MediaFiles {
  final String root;
  MediaFiles(this.root);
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
        final bytes = base64Decode(value);
        final id = digest.sha256.convert(bytes).toString();
        final file = File('$root/$id');
        if (!await file.exists()) {
          await file.parent.create(recursive: true);
          final tmp = File('${file.path}.${uid()}');
          await tmp.writeAsBytes(bytes, flush: true);
          await tmp.rename(file.path);
        }
        m[k] = 'media:$id';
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
