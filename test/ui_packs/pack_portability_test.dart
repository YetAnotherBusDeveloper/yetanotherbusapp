// Also run with --platform chrome: numeric and Unicode handling must agree
// between the Dart VM and the JS runtime. No dart:io or real user settings.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_library.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_view.dart';

const source = '''
{
  "schema":1, "version":1, "id":"test.metro", "author":"Test",
  "name":{"zh":"搭車 🚌","en":"Ride"},
  "theme":{"seed":"#123456"},
  "surfaces":{"search":{"input":"bottom"}},
  "pages":[{"id":"home","title":"Home","blocks":[
    {"type":"toggle","key":"ride","label":"Switch"},
    {"type":"actions","when":"flag.ride","items":["metro"]}
  ]}]
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Unicode, color, duplicate keys and integers have one wire contract',
    () {
      final pack = UiPack.decode(source);
      expect(pack.name.zh, '搭車 🚌');
      expect(pack.theme.seed, 0xff123456);
      expect(pack.search!.fields, PackResultField.values);
      for (final invalid in [
        source.replaceFirst('"version":1', '"version":1.0'),
        source.replaceFirst('"version":1', '"version":1e0'),
        source.replaceFirst('"version":1', r'"version":1,"versi\u006fn":2'),
        source.replaceFirst('Test', r'\u202e'),
        source.replaceFirst('Test', r'\ud800'),
        source.replaceFirst('Test', '車' * 6000),
        source.replaceFirst('metro"]', 'account"]'),
      ]) {
        expect(
          () => UiPack.decode(invalid),
          throwsA(isA<PackFormatException>()),
        );
      }
    },
  );

  testWidgets('activate, paint, reload, dispatch and reset on this runtime', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final first = PackLibrary();
    addTearDown(first.dispose);
    await first.restore();
    final entry = await first.install(UiPack.decode(source), PackOrigin.local);
    await first.activate(entry);
    final actions = <PackAction>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: PackView(
            pack: first.active!.pack,
            data: (favorites: null, regions: 1),
            departures: (_) => throw StateError('not declared'),
            open: actions.add,
            onFrame: (healthy) {
              if (healthy) first.acknowledge(entry);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Metro'), findsNothing);
    await tester.tap(find.text('Switch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Metro'));
    await tester.pumpAndSettle();
    expect(actions, [PackAction.metro]);
    final again = PackLibrary();
    addTearDown(again.dispose);
    await again.restore();
    expect(again.active!.pack.source, jsonEncode(jsonDecode(source)));
    expect(again.active!.pack.initialFlags['ride'], isFalse);
    await again.useOriginal();
    expect(again.active, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
