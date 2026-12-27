import 'dart:convert';
import 'dart:io';

import 'package:taiwanbus_flutter/ui_packs/pack.dart';

UiPack example(String file, {int? version}) {
  final source = File('assets/ui_packs/$file.json').readAsStringSync();
  if (version == null) return UiPack.decode(source);
  return UiPack.decode(
    jsonEncode((jsonDecode(source) as Map)..['version'] = version),
  );
}

Map<String, Object?> document({
  String id = 'community.rider',
  int version = 1,
  List<Object?>? blocks,
}) => {
  'schema': 1,
  'version': version,
  'id': id,
  'name': '🚌 Rider',
  'author': 'A',
  'pages': [
    {
      'id': 'home',
      'title': 'Home',
      'blocks':
          blocks ??
          [
            {
              'type': 'actions',
              'items': ['search'],
            },
          ],
    },
  ],
};

UiPack fixture({String id = 'community.rider', int version = 1}) =>
    UiPack.decode(jsonEncode(document(id: id, version: version)));
