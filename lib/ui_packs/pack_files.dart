import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import 'pack.dart';

/// Only trusted Studio buttons call this. There is intentionally no file,
/// share or URL action in the pack vocabulary.
abstract final class PackFiles {
  static const _types = [
    XTypeGroup(
      label: 'YABus JSON',
      extensions: ['json'],
      mimeTypes: ['application/json'],
      uniformTypeIdentifiers: ['public.json'],
    ),
  ];

  static Future<String?> pick() async {
    final file = await openFile(acceptedTypeGroups: _types);
    if (file == null) return null;
    return read(file);
  }

  static Future<String> read(XFile file) async {
    const tooLarge = PackFormatException(r'$', PackIssue.limit);
    if (await file.length() > UiPack.maxBytes) throw tooLarge;
    final bytes = <int>[];
    await for (final chunk in file.openRead()) {
      if (bytes.length + chunk.length > UiPack.maxBytes) throw tooLarge;
      bytes.addAll(chunk);
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const PackFormatException(r'$', PackIssue.syntax);
    }
  }

  static bool get saveDialog =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static String name(UiPack pack) => 'yabus-${pack.id}-v${pack.version}.json';

  static XFile file(UiPack pack) => XFile.fromData(
    utf8.encode(pack.source),
    name: name(pack),
    mimeType: 'application/json',
  );

  static Future<void> export(UiPack pack, Rect? anchor) async {
    if (saveDialog) {
      final location = await getSaveLocation(
        suggestedName: name(pack),
        acceptedTypeGroups: _types,
      );
      if (location != null) await file(pack).saveTo(location.path);
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [file(pack)],
        fileNameOverrides: [name(pack)],
        sharePositionOrigin: anchor,
      ),
    );
  }
}
