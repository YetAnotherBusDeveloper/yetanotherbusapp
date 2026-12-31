import 'dart:convert';
import 'dart:io';

import 'package:taiwanbus_flutter/ui_packs/pack.dart';

/// Offline check for authors and catalogue review. No app initialization.
Future<void> main(List<String> args) async {
  final convert = args.firstOrNull == '--convert';
  if (args.isEmpty ||
      args.contains('--help') ||
      (convert && args.length != 3)) {
    stdout.writeln('dart run tool/ui_pack.dart <pack.json> [more.json ...]');
    stdout.writeln(
      'dart run tool/ui_pack.dart --convert <draft.json> <new.json>',
    );
    exitCode = args.contains('--help') ? 0 : 64;
    return;
  }
  final sources = convert ? [args[1]] : args;
  final ids = <String>{};
  for (final (index, path) in sources.indexed) {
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
      final source = await file.readAsString(encoding: utf8);
      final pack = convert
          ? PackImport.parse(source).pack
          : UiPack.decode(source);
      if (!ids.add(pack.id)) {
        throw const PackFormatException('id', PackIssue.duplicate);
      }
      if (convert) {
        if (!args[2].endsWith('.json')) {
          stderr.writeln('Expected a new .json output file');
          exitCode = 1;
          return;
        }
        final output = File(args[2]);
        await output.create(exclusive: true);
        await output.writeAsString(pack.source, encoding: utf8);
      }
      stdout.writeln(
        '$label: OK ${pack.id} v${pack.version}, ${pack.pages.length} pages, '
        'favorites=${pack.usesFavorites}, arrivals=${pack.hasDepartures}, '
        'search=${pack.search != null}, station=${pack.station != null}, '
        'route=${pack.route != null}, arrivalTemplate=${pack.arrival != null}',
      );
    } on PackFormatException catch (error) {
      stderr.writeln('$label: $error');
      exitCode = 1;
    } on FileSystemException {
      stderr.writeln('$label: cannot read input or create a new output file');
      exitCode = 1;
    } on FormatException {
      stderr.writeln('$label: invalid UTF-8');
      exitCode = 1;
    }
  }
}
