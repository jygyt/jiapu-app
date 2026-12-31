import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'book.dart';
import 'diagnostics.dart';
import 'guapu_codec.dart';
import 'vault.dart';
import 'storage.dart';

Future<void> attachDiagnostics() async {
  try {
    await diagnostics.attach('${await getDatabasesPath()}/diagnostics.log');
  } catch (_) {}
}

Future<File> marker() async => File('${await getDatabasesPath()}/active.txt');
Future<LocalStore> activeStore() async {
  final f = await marker();
  final name = await f.exists() ? await f.readAsString() : 'jiapu.db';
  if (!RegExp(r'^(jiapu|restore-[a-f0-9]+)\.db$').hasMatch(name))
    throw const FormatException();
  if (await f.exists() && !await File('${f.parent.path}/$name').exists())
    throw const FormatException();
  return LocalStore.open(name);
}

Future<String?> passwordDialog(BuildContext context, bool create) async {
  String pw = '', again = '';
  final key = GlobalKey<FormState>();
  return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
              title: Text(create ? '设置备份密码' : '输入备份密码'),
              content: Form(
                  key: key,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextFormField(
                        obscureText: true,
                        decoration: const InputDecoration(labelText: '密码'),
                        onChanged: (v) => pw = v,
                        validator: (v) =>
                            create && pw.length < 10 ? '请至少输入 10 位' : null),
                    if (create) ...[
                      TextFormField(
                          obscureText: true,
                          decoration: const InputDecoration(labelText: '再次输入'),
                          onChanged: (v) => again = v,
                          validator: (v) => pw != again ? '两次密码不同' : null),
                      const Text('请另行保存密码，遗失后无法找回。')
                    ]
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c), child: const Text('取消')),
                FilledButton(
                    onPressed: () {
                      if (key.currentState!.validate()) Navigator.pop(c, pw);
                    },
                    child: const Text('确认'))
              ]));
}

bool _isCommonPlainImage(Uint8List data) {
  // JPEG (FF D8 FF) or WebP (RIFF....WEBP)
  if (data.length >= 3 &&
      data[0] == 0xFF &&
      data[1] == 0xD8 &&
      data[2] == 0xFF) {
    return true;
  }
  if (data.length >= 12 &&
      data[0] == 0x52 &&
      data[1] == 0x49 &&
      data[2] == 0x46 &&
      data[3] == 0x46 &&
      data[8] == 0x57 &&
      data[9] == 0x45 &&
      data[10] == 0x42 &&
      data[11] == 0x50) {
    return true;
  }
  return false;
}

Future<Library?> decodeBackupBytes(BuildContext context, Uint8List data) async {
  if (GuapuCodec.isGuapuCandidate(data)) {
    return GuapuCodec.decode(data).library;
  }
  if (_isCommonPlainImage(data)) {
    throw const FormatException(guapuMissingPayloadMessage);
  }
  if (utf8.decode(data.take(4).toList(), allowMalformed: true) != 'JP02') {
    try {
      return Library.parse(utf8.decode(data));
    } on FormatException catch (e) {
      if (e.message.isNotEmpty && RegExp(r'[\u4e00-\u9fff]').hasMatch(e.message)) {
        rethrow;
      }
      throw const FormatException('无法识别该备份文件，请核对文件格式或完整性');
    } catch (_) {
      throw const FormatException('无法识别该备份文件，请核对文件格式或完整性');
    }
  }
  final pw = await passwordDialog(context, false);
  if (pw == null) return null;
  try {
    return Library.parse(await unlock(data, pw));
  } catch (_) {
    throw const FormatException('密码错误或备份损坏');
  }
}

Future<Library?> pickBackup(BuildContext context) async {
  final f = await FilePicker.platform.pickFiles(withData: true);
  if (f == null || !context.mounted) return null;
  final data = f.files.single.bytes;
  if (data == null) throw const FormatException('无法读取所选文件');
  return decodeBackupBytes(context, data);
}

class Recovery extends StatelessWidget {
  final VoidCallback retry;
  const Recovery(this.retry, {super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('恢复家谱')),
      body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('无法打开原数据库。恢复到新库会保留原文件。'),
        TextButton(onPressed: retry, child: const Text('重新尝试')),
        FilledButton(
            onPressed: () async {
              try {
                final lib = await pickBackup(context);
                if (lib == null || lib.books.isEmpty) return;
                final name = 'restore-${uid()}.db';
                final store = await LocalStore.open(name);
                try {
                  await store.save(lib.encode());
                  if ((await store.load()).books.length != lib.books.length)
                    throw const FormatException();
                } finally {
                  await store.db.close();
                }
                final m = await marker();
                final tmp = await File('${m.path}.tmp')
                    .writeAsString(name, flush: true);
                await tmp.rename(m.path);
                retry();
              } catch (e, st) {
                diagnostics.record('recovery.restore', e, st);
                if (context.mounted)
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('恢复失败，请检查文件、密码和剩余空间')));
              }
            },
            child: const Text('从外部备份恢复到新库')),
        TextButton(
            onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                    builder: (_) => const DiagnosticLogPage())),
            child: const Text('查看诊断日志'))
      ])));
}
