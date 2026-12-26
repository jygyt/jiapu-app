import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

final diagnostics = DiagnosticLog();

class DiagnosticLog {
  final int maxEntries;
  final int maxBytes;
  final List<String> _entries = [];
  File? _file;
  Future<void> _pending = Future<void>.value();
  bool _handlersInstalled = false;

  DiagnosticLog({this.maxEntries = 200, this.maxBytes = 256 * 1024});

  static final RegExp _bearerPattern = RegExp(
    r'(Bearer\s+)[^\s,;"]+',
    caseSensitive: false,
  );
  static final RegExp _secretParamPattern = RegExp(
    r'\b(password|passwd|pwd|token|secret|authorization|keyPassword|storePassword)\s*([=:])\s*[^\s&;,\]"}]+',
    caseSensitive: false,
  );
  static final RegExp _base64BlobPattern = RegExp(r'[A-Za-z0-9+/]{180,}={0,2}');

  static String sanitize(String raw) {
    var cleaned = raw.replaceAll('\r', ' ').replaceAll('\n', ' | ');
    cleaned = cleaned.replaceAllMapped(
      _bearerPattern,
      (m) => '${m[1]}[REDACTED]',
    );
    cleaned = cleaned.replaceAllMapped(
      _secretParamPattern,
      (m) => '${m[1]}${m[2]}[REDACTED]',
    );
    cleaned = cleaned.replaceAll(_base64BlobPattern, '[BINARY_OMITTED]');
    if (cleaned.length > 600) {
      cleaned = '${cleaned.substring(0, 600)}…(truncated)';
    }
    return cleaned.trim();
  }

  Future<void> attach(String path) async {
    _file = File(path);
    try {
      if (await _file!.exists()) {
        final content = await _file!.readAsString();
        final lines = content
            .split('\n')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        _entries
          ..clear()
          ..addAll(lines);
        _trim();
      }
    } catch (_) {
      // Ignore unreadable legacy log files so startup is never blocked.
    }
  }

  void installGlobalHandlers({
    void Function(FlutterErrorDetails)? previousFlutterError,
    bool installPlatformHandler = true,
  }) {
    if (_handlersInstalled && previousFlutterError == null) return;
    _handlersInstalled = true;
    final prevFlutter = previousFlutterError ?? FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      record('flutter', details.exception, details.stack, details.library);
      if (prevFlutter != null) {
        prevFlutter(details);
      } else {
        FlutterError.presentError(details);
      }
    };
    if (installPlatformHandler) {
      final prevPlatform = ui.PlatformDispatcher.instance.onError;
      ui.PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        record('platform', error, stack);
        if (prevPlatform != null) return prevPlatform(error, stack);
        return true;
      };
    }
  }

  void record(
    String source,
    Object error, [
    StackTrace? stack,
    String? contextNote,
  ]) {
    try {
      final stamp = DateTime.now().toIso8601String();
      final head = contextNote == null || contextNote.isEmpty
          ? '[$stamp] [$source]'
          : '[$stamp] [$source/$contextNote]';
      final msg = sanitize(error.toString());
      final stackSummary = stack == null ? '' : _formatStack(stack);
      final line = stackSummary.isEmpty
          ? '$head ${error.runtimeType}: $msg'
          : '$head ${error.runtimeType}: $msg :: $stackSummary';
      _entries.add(line);
      _trim();
      _enqueueWrite();
    } catch (_) {
      // Diagnostic logging must never throw back into caller code.
    }
  }

  String _formatStack(StackTrace stack) {
    final frames = stack
        .toString()
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(8)
        .join(' <- ');
    return sanitize(frames);
  }

  void _trim() {
    while (_entries.length > maxEntries) {
      _entries.removeAt(0);
    }
    var total = _entries.fold<int>(0, (sum, e) => sum + e.length + 1);
    while (total > maxBytes && _entries.length > 1) {
      total -= _entries.removeAt(0).length + 1;
    }
  }

  void _enqueueWrite() {
    final target = _file;
    if (target == null) return;
    final payload = '${_entries.join('\n')}\n';
    _pending = _pending.then((_) async {
      try {
        await target.parent.create(recursive: true);
        final tmp = File('${target.path}.tmp');
        await tmp.writeAsString(payload, flush: true);
        await tmp.rename(target.path);
      } catch (_) {
        // Ignore disk errors when writing diagnostics.
      }
    });
  }

  Future<void> flush() => _pending;

  List<String> entries() => _entries.reversed.toList(growable: false);

  String exportText() {
    final header = [
      '家谱运行诊断日志（仅含异常摘要，不含族谱正文与密码）',
      '导出时间：${DateTime.now().toIso8601String()}',
      '系统平台：${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      '记录条数：${_entries.length}',
      '---',
    ].join('\n');
    if (_entries.isEmpty) return '$header\n暂无异常记录\n';
    return '$header\n${entries().join('\n')}\n';
  }

  Future<void> clear() async {
    _entries.clear();
    final target = _file;
    if (target == null) return;
    _pending = _pending.then((_) async {
      try {
        if (await target.exists()) await target.delete();
      } catch (_) {}
    });
    await _pending;
  }
}

class DiagnosticLogPage extends StatefulWidget {
  final DiagnosticLog? log;
  const DiagnosticLogPage({super.key, this.log});

  @override
  State<DiagnosticLogPage> createState() => _DiagnosticLogPageState();
}

class _DiagnosticLogPageState extends State<DiagnosticLogPage> {
  DiagnosticLog get _log => widget.log ?? diagnostics;

  Future<void> _export() async {
    try {
      final path = await FilePicker.platform.saveFile(
        fileName: 'jiapu-diagnostics-${DateTime.now().millisecondsSinceEpoch}.txt',
        bytes: Uint8List.fromList(utf8.encode(_log.exportText())),
      );
      if (path != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('诊断日志已导出')));
      }
    } catch (e, st) {
      _log.record('diagnostics.export', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('导出失败，请检查存储权限')));
      }
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('清空诊断日志？'),
        content: const Text('仅清除本机异常记录，不影响任何族谱数据。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _log.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final list = _log.entries();
    return Scaffold(
      appBar: AppBar(
        title: Text('运行诊断日志 · ${list.length} 条'),
        actions: [
          if (list.isNotEmpty)
            TextButton(onPressed: _export, child: const Text('导出')),
          if (list.isNotEmpty)
            TextButton(onPressed: _clear, child: const Text('清空')),
        ],
      ),
      body: list.isEmpty
          ? const Center(child: Text('暂无异常记录'))
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: list.length,
              separatorBuilder: (_, __) => const Divider(height: 16),
              itemBuilder: (_, i) => SelectableText(
                list[i],
                style: const TextStyle(fontSize: 12, height: 1.5),
              ),
            ),
    );
  }
}
