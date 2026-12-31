import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'book.dart';
import 'records.dart';

const int maxGuapuPayloadBytes = 48 * 1024 * 1024;
const int maxGuapuFileBytes = 64 * 1024 * 1024;
const String _guapuFormat = 'jiapu-guapu';
const int _guapuSchemaVersion = 1;
const String _guapuXmlNs = 'https://jiapu.local/ns/guapu/1.0/';

const String guapuMissingPayloadMessage =
    '未在文件中找到可导入的挂谱数据。该文件可能是普通图片、隐私版挂谱，或经微信普通图片压缩丢失了内嵌数据（建议使用挂谱 PDF 或按文件发送）。';

class GuapuPayloadTooLargeException extends FormatException {
  const GuapuPayloadTooLargeException([
    super.message = '族谱内嵌数据超出挂谱体积上限（48 MB / 总文件 64 MB）',
  ]);
}

class GuapuDecoded {
  final Library library;
  final Map<String, dynamic> options;
  final String sourceFormat;
  const GuapuDecoded({
    required this.library,
    required this.options,
    required this.sourceFormat,
  });
}

Book prepareGuapuPayloadBook(
  Book data, {
  String? branchScope,
  bool stripPhotos = false,
}) {
  final copy = cloneBook(data);
  copy.trash.clear();
  copy.archived.clear();

  final activeIds = {for (final p in copy.people) p.id};
  copy.links
      .removeWhere((e) => !activeIds.contains(e.$1) || !activeIds.contains(e.$2));

  for (final p in copy.people) {
    if (stripPhotos) {
      p.info.remove('avatar');
    }
    for (final k in p.info.keys.toList()) {
      if (k.startsWith('marriage:')) {
        final peerId = k.substring('marriage:'.length);
        if (!activeIds.contains(peerId)) {
          p.info.remove(k);
        }
        continue;
      }
      final parts = k.split(' · ');
      if (parts.length == 2) {
        final prefix = parts.first;
        final peerId = parts.last;
        final isCrossMemberKey = prefix == '婚姻' ||
            careTypes.contains(prefix) ||
            careTypes.any((c) => prefix == '$c 子女');
        if (isCrossMemberKey && !activeIds.contains(peerId)) {
          p.info.remove(k);
        }
      }
    }
  }

  for (final k in copy.meta.keys.toList()) {
    if (k.startsWith('pending:')) {
      copy.meta.remove(k);
      continue;
    }
    var removedPerPerson = false;
    for (final prefix in const [
      '行传:',
      'archive:个人相册:',
      'archive:人生经历:',
    ]) {
      if (k.startsWith(prefix)) {
        final id = k.substring(prefix.length);
        if (!activeIds.contains(id)) {
          copy.meta.remove(k);
        }
        removedPerPerson = true;
        break;
      }
    }
    if (removedPerPerson) continue;

    if (branchScope != null) {
      if (k.startsWith('branch:') && k != 'branch:$branchScope') {
        copy.meta.remove(k);
        continue;
      }
      if (k == 'archive:家族相册' ||
          k == 'archive:墓葬档案' ||
          k == 'archive:资料待考箱') {
        copy.meta.remove(k);
        continue;
      }
    }
  }

  if (stripPhotos) {
    for (final k in copy.meta.keys.toList()) {
      if (k == 'archive:家族相册' ||
          k == 'archive:墓葬档案' ||
          k.startsWith('archive:个人相册:')) {
        final raw = copy.meta[k];
        if (raw == null || raw.isEmpty) continue;
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              item.remove('image');
            }
          }
          copy.meta[k] = jsonEncode(list);
        }
      }
    }
  }

  return copy;
}

class _BoundedBytesSink implements Sink<List<int>> {
  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int _total = 0;

  _BoundedBytesSink(this.maxBytes);

  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > maxBytes) {
      throw const FormatException('挂谱内嵌数据超出安全上限，已拒绝解压');
    }
    _builder.add(data);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _builder.takeBytes();
}

class GuapuCodec {
  static const List<int> _pngSig = [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  ];
  static const List<int> _pdfSig = [0x25, 0x50, 0x44, 0x46, 0x2D]; // %PDF-

  static bool isPng(Uint8List bytes) {
    if (bytes.length < _pngSig.length) return false;
    for (int i = 0; i < _pngSig.length; i++) {
      if (bytes[i] != _pngSig[i]) return false;
    }
    return true;
  }

  static bool isPdf(Uint8List bytes) {
    if (bytes.length < _pdfSig.length) return false;
    for (int i = 0; i < _pdfSig.length; i++) {
      if (bytes[i] != _pdfSig[i]) return false;
    }
    return true;
  }

  static bool isGuapuCandidate(Uint8List bytes) => isPng(bytes) || isPdf(bytes);

  static Uint8List encodeEnvelope(
    String backupJson, {
    Map<String, dynamic> options = const {},
    DateTime? exportedAt,
  }) {
    final backupBytes = utf8.encode(backupJson);
    if (backupBytes.length > maxGuapuPayloadBytes) {
      throw const GuapuPayloadTooLargeException();
    }
    final envelope = jsonEncode({
      'format': _guapuFormat,
      'schemaVersion': _guapuSchemaVersion,
      'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'options': options,
      'backup': backupJson,
    });
    final encoded = Uint8List.fromList(utf8.encode(envelope));
    if (encoded.length > maxGuapuPayloadBytes + 1024 * 1024) {
      throw const GuapuPayloadTooLargeException();
    }
    return encoded;
  }

  static Uint8List embedInPng(Uint8List pngBytes, Uint8List envelopeUtf8) {
    if (!isPng(pngBytes)) {
      throw const FormatException('目标字节不是合法 PNG 图片');
    }
    final iendOffset = _findPngIendOffset(pngBytes);
    final compressed = io.zlib.encode(envelopeUtf8);
    final chunkData = BytesBuilder(copy: false)
      ..add(ascii.encode(_guapuFormat))
      ..addByte(0) // null terminator after keyword
      ..addByte(1) // compression flag = compressed
      ..addByte(0) // compression method = zlib/deflate
      ..addByte(0) // empty language tag
      ..addByte(0) // empty translated keyword
      ..add(compressed);
    final dataBytes = chunkData.takeBytes();
    final typeBytes = ascii.encode('iTXt');
    final typeAndData = Uint8List(typeBytes.length + dataBytes.length)
      ..setRange(0, typeBytes.length, typeBytes)
      ..setRange(typeBytes.length, typeBytes.length + dataBytes.length, dataBytes);
    final crc = getCrc32(typeAndData);

    final totalLen = pngBytes.length + 12 + dataBytes.length;
    if (totalLen > maxGuapuFileBytes) {
      throw const GuapuPayloadTooLargeException();
    }

    final out = BytesBuilder(copy: false);
    out.add(pngBytes.sublist(0, iendOffset));
    out.add(_uint32BE(dataBytes.length));
    out.add(typeAndData);
    out.add(_uint32BE(crc));
    out.add(pngBytes.sublist(iendOffset));
    return out.takeBytes();
  }

  static XmlDocument buildXmpMetadata(Uint8List envelopeUtf8) {
    final digestHex = sha256.convert(envelopeUtf8).toString();
    final compressed = io.zlib.encode(envelopeUtf8);
    final encoded = base64Encode(compressed);
    final builder = XmlBuilder();
    builder.element(
      'x:xmpmeta',
      attributes: const {'xmlns:x': 'adobe:ns:meta/'},
      nest: () {
        builder.element(
          'rdf:RDF',
          attributes: const {
            'xmlns:rdf': 'http://www.w3.org/1999/02/22-rdf-syntax-ns#',
          },
          nest: () {
            builder.element(
              'rdf:Description',
              attributes: const {
                'rdf:about': '',
                'xmlns:jiapu': _guapuXmlNs,
              },
              nest: () {
                builder.element(
                  'jiapu:guapu',
                  attributes: {
                    'format': _guapuFormat,
                    'version': '$_guapuSchemaVersion',
                    'encoding': 'zlib+base64',
                    'sha256': digestHex,
                  },
                  nest: () => builder.text(encoded),
                );
              },
            );
          },
        );
      },
    );
    return builder.buildDocument();
  }

  static GuapuDecoded decode(Uint8List bytes) {
    if (bytes.length > maxGuapuFileBytes) {
      throw const FormatException('文件过大，超出挂谱导入安全上限（64 MB）');
    }
    if (isPng(bytes)) {
      return _decodePng(bytes);
    }
    if (isPdf(bytes)) {
      return _decodePdf(bytes);
    }
    throw const FormatException(guapuMissingPayloadMessage);
  }

  static int _findPngIendOffset(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    int offset = _pngSig.length;
    while (offset + 12 <= bytes.length) {
      final length = view.getUint32(offset, Endian.big);
      final nextOffset = offset + 12 + length;
      if (nextOffset > bytes.length) {
        throw const FormatException('PNG 文件结构损坏，块长度越界');
      }
      if (bytes[offset + 4] == 0x49 && // I
          bytes[offset + 5] == 0x45 && // E
          bytes[offset + 6] == 0x4E && // N
          bytes[offset + 7] == 0x44) {
        // D
        return offset;
      }
      offset = nextOffset;
    }
    throw const FormatException('PNG 文件缺少结束标识，结构不完整');
  }

  static GuapuDecoded _decodePng(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    int offset = _pngSig.length;
    final keywordBytes = ascii.encode(_guapuFormat);

    while (offset + 12 <= bytes.length) {
      final length = view.getUint32(offset, Endian.big);
      final nextOffset = offset + 12 + length;
      if (nextOffset > bytes.length) {
        throw const FormatException('PNG 文件结构损坏，无法读取挂谱数据');
      }
      final isIend = bytes[offset + 4] == 0x49 && // I
          bytes[offset + 5] == 0x45 && // E
          bytes[offset + 6] == 0x4E && // N
          bytes[offset + 7] == 0x44; // D
      if (isIend) {
        throw const FormatException(guapuMissingPayloadMessage);
      }
      final isITXt = bytes[offset + 4] == 0x69 && // i
          bytes[offset + 5] == 0x54 && // T
          bytes[offset + 6] == 0x58 && // X
          bytes[offset + 7] == 0x74; // t
      if (isITXt && length > keywordBytes.length + 5) {
        final dataStart = offset + 8;
        final dataEnd = dataStart + length;
        var keywordMatch = bytes[dataStart + keywordBytes.length] == 0;
        if (keywordMatch) {
          for (int i = 0; i < keywordBytes.length; i++) {
            if (bytes[dataStart + i] != keywordBytes[i]) {
              keywordMatch = false;
              break;
            }
          }
        }
        if (keywordMatch) {
          final storedCrc = view.getUint32(dataEnd, Endian.big);
          final actualCrc = getCrc32(bytes.sublist(offset + 4, dataEnd));
          if (storedCrc != actualCrc) {
            throw const FormatException('挂谱 PNG 数据校验失败，文件可能已损坏');
          }
          var cursor = dataStart + keywordBytes.length + 1;
          final compressionFlag = bytes[cursor++];
          final compressionMethod = bytes[cursor++];
          if (compressionFlag != 1 || compressionMethod != 0) {
            throw const FormatException('挂谱 PNG 压缩格式不受支持');
          }
          // Skip null-terminated languageTag and translatedKeyword.
          for (int skip = 0; skip < 2; skip++) {
            while (cursor < dataEnd && bytes[cursor] != 0) {
              cursor++;
            }
            if (cursor >= dataEnd) {
              throw const FormatException('挂谱 PNG 元数据块格式损坏');
            }
            cursor++;
          }
          final compressed = bytes.sublist(cursor, dataEnd);
          final inflated = _boundedInflate(compressed, maxGuapuFileBytes);
          return _parseEnvelope(inflated, 'png');
        }
      }
      offset = nextOffset;
    }
    throw const FormatException('PNG 文件结构损坏，缺少结束标识');
  }

  static GuapuDecoded _decodePdf(Uint8List bytes) {
    final openTag = ascii.encode('<jiapu:guapu');
    final closeTag = ascii.encode('</jiapu:guapu>');
    final start = _indexOfBytes(bytes, openTag, 0);
    if (start < 0) {
      throw const FormatException(guapuMissingPayloadMessage);
    }
    final endStart = _indexOfBytes(bytes, closeTag, start + openTag.length);
    if (endStart < 0) {
      throw const FormatException('挂谱 PDF 元数据不完整，无法读取');
    }
    final end = endStart + closeTag.length;
    final String snippet;
    try {
      snippet = utf8.decode(bytes.sublist(start, end), allowMalformed: false);
    } on FormatException {
      throw const FormatException('挂谱 PDF 元数据编码损坏，文件可能已损坏');
    }
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(
        '<root xmlns:jiapu="$_guapuXmlNs">$snippet</root>',
      );
    } on XmlException {
      throw const FormatException('挂谱 PDF 元数据解析失败，文件可能已损坏');
    }
    final elem = doc.rootElement.childElements.firstOrNull;
    if (elem == null ||
        elem.getAttribute('format') != _guapuFormat ||
        elem.getAttribute('version') != '$_guapuSchemaVersion' ||
        elem.getAttribute('encoding') != 'zlib+base64') {
      throw const FormatException('挂谱 PDF 数据版本或编码不受支持');
    }
    final expectedSha = elem.getAttribute('sha256') ?? '';
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha)) {
      throw const FormatException('挂谱 PDF 缺少有效校验摘要');
    }
    final rawText = elem.innerText.replaceAll(RegExp(r'\s+'), '');
    final Uint8List compressed;
    try {
      compressed = base64Decode(rawText);
    } on FormatException {
      throw const FormatException('挂谱 PDF 数据编码损坏');
    }
    final inflated = _boundedInflate(compressed, maxGuapuFileBytes);
    final actualSha = sha256.convert(inflated).toString();
    if (actualSha != expectedSha) {
      throw const FormatException('挂谱 PDF 数据校验失败，文件可能已损坏');
    }
    return _parseEnvelope(inflated, 'pdf');
  }

  static Uint8List _boundedInflate(Uint8List compressed, int maxBytes) {
    final sink = _BoundedBytesSink(maxBytes);
    final converter = io.ZLibDecoder().startChunkedConversion(sink);
    try {
      const chunkSize = 65536;
      for (int offset = 0; offset < compressed.length; offset += chunkSize) {
        final end = offset + chunkSize < compressed.length
            ? offset + chunkSize
            : compressed.length;
        converter.add(compressed.sublist(offset, end));
      }
      converter.close();
      return sink.takeBytes();
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('挂谱压缩数据损坏，无法解压');
    }
  }

  static GuapuDecoded _parseEnvelope(Uint8List inflated, String sourceFormat) {
    final Object? decodedJson;
    try {
      decodedJson = jsonDecode(utf8.decode(inflated));
    } catch (_) {
      throw const FormatException('挂谱数据结构损坏，无法解析');
    }
    if (decodedJson is! Map ||
        decodedJson['format'] != _guapuFormat ||
        decodedJson['schemaVersion'] != _guapuSchemaVersion ||
        decodedJson['backup'] is! String) {
      throw const FormatException('挂谱数据格式不匹配或版本不受支持');
    }
    final Library lib;
    try {
      lib = Library.parse(decodedJson['backup'] as String);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('挂谱内嵌族谱数据损坏，无法解析');
    }
    if (lib.books.isEmpty) {
      throw const FormatException('挂谱文件中没有族谱记录');
    }
    if (lib.books.length != 1) {
      throw const FormatException('挂谱文件应仅包含一本族谱');
    }
    final options = decodedJson['options'] is Map
        ? Map<String, dynamic>.from(decodedJson['options'] as Map)
        : <String, dynamic>{};
    return GuapuDecoded(
      library: lib,
      options: options,
      sourceFormat: sourceFormat,
    );
  }

  static Uint8List _uint32BE(int value) {
    final bd = ByteData(4)..setUint32(0, value, Endian.big);
    return bd.buffer.asUint8List();
  }

  static int _indexOfBytes(Uint8List haystack, List<int> needle, int from) {
    if (needle.isEmpty || from < 0 || from + needle.length > haystack.length) {
      return -1;
    }
    final first = needle[0];
    final limit = haystack.length - needle.length;
    for (int i = from; i <= limit; i++) {
      if (haystack[i] != first) continue;
      var match = true;
      for (int j = 1; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }
}
