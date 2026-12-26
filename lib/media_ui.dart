import 'dart:convert';

import 'package:flutter/material.dart';

import 'book.dart';
import 'vault.dart';

class MediaScope extends InheritedWidget {
  final MediaFiles? media;
  const MediaScope({super.key, required this.media, required super.child});

  static MediaFiles? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MediaScope>()?.media;

  @override
  bool updateShouldNotify(MediaScope oldWidget) =>
      oldWidget.media?.root != media?.root;
}

ImageProvider? mediaImageProvider(String? data, {MediaFiles? media}) {
  if (data == null || data.isEmpty) return null;
  final file = media?.fileForRef(data);
  if (file != null) return FileImage(file);
  if (isMediaRef(data)) return null;
  try {
    return MemoryImage(base64Decode(data));
  } catch (_) {
    return null;
  }
}
