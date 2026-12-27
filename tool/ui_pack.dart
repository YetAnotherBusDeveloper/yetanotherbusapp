import 'dart:convert';
import 'dart:io';

import 'package:taiwanbus_flutter/ui_packs/pack.dart';

/// Offline check for authors and catalogue review. No app initialization.
Future<void> main(List<String> args) async {
  if (args.isEmpty || args.contains('--help')) {
    stdout.writeln('dart run tool/ui_pack.dart <pack.json> [more.json ...]');
    exitCode = args.isEmpty ? 64 : 0;
    return;
  }
  final ids = <String>{};
  for (final (index, path) in args.indexed) {
    final label = 'document ${index + 1}';
    try {
      final file = File(path);
      if (!path.endsWith('.json') || !await file.exists()) {
        stderr.writeln('$label: expected a .json file');
        exitCode = 1;
        continue;
      }
      if (await file.length() > UiPack.maxBytes) {
        throw const PackFormatException(r'$', PackIssue.limit);
      }
      final pack = UiPack.decode(await file.readAsString(encoding: utf8));
      if (!ids.add(pack.id)) {
        throw const PackFormatException('id', PackIssue.duplicate);
      }
      stdout.writeln(
        '$label: OK ${pack.id} v${pack.version}, ${pack.pages.length} pages, '
        'favorites=${pack.usesFavorites}, arrivals=${pack.hasDepartures}',
      );
    } on PackFormatException catch (error) {
      stderr.writeln('$label: $error');
      exitCode = 1;
    } on FileSystemException {
      stderr.writeln('$label: cannot read file');
      exitCode = 1;
    } on FormatException {
      stderr.writeln('$label: invalid UTF-8');
      exitCode = 1;
    }
  }
}
