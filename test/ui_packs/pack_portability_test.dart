// Also run with --platform chrome: numeric and Unicode handling must agree
// between the Dart VM and the JS runtime. No dart:io or real user settings.
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_files.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_library.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_view.dart';
import 'package:taiwanbus_flutter/ui_packs/route_sample.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';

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

  testWidgets(
    'route layers and templates have the same portable semantics without live services',
    (tester) async {
      // The browser test runs in a fake clock with no application asset
      // server. Exercise this contract without network or dart:io. Actual
      // bundled files are covered by catalog_review and release smoke tests.
      final input = jsonEncode({
        ...jsonDecode(source) as Map,
        'components': [
          {
            'id': 'time',
            'body': {
              'type': 'choose',
              'test': 'layer.compact',
              'children': [
                {'type': 'eta', 'size': 48},
                {'type': 'eta', 'size': 62},
              ],
            },
          },
        ],
        'surfaces': {
          'route': {
            'layers': [
              {'key': 'compact', 'label': 'Compact'},
              {'key': 'tools', 'label': 'Tools'},
            ],
            'item': {
              'type': 'row',
              'children': [
                {'type': 'field', 'bind': 'stop'},
                {'type': 'use', 'id': 'time'},
                {'type': 'button', 'action': 'remind', 'when': 'layer.tools'},
              ],
            },
          },
        },
      });
      final pack = UiPack.decode(input);
      expect(pack.route!.item.layerMask, 3);
      expect(pack.transitActions, contains(TransitAction.remind));
      expect(PackImport.parse(pack.source).pack.digest, pack.digest);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: PackRoutePreview(pack: pack),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<EtaBadge>(find.byType(EtaBadge).first).size, 62);
      await tester.tap(find.byKey(const ValueKey('route-layers')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('route-layer-compact')));
      await tester.pumpAndSettle();
      expect(tester.widget<EtaBadge>(find.byType(EtaBadge).first).size, 48);
      expect(pack.source, UiPack.decode(input).source);
      await tester.pumpWidget(const SizedBox.shrink());
      for (final invalid in [
        pack.source.replaceFirst('"size":48', '"size":48.0'),
        pack.source.replaceFirst('layer.compact', 'layer.unknown'),
        pack.source.replaceFirst('"type":"eta"', '"type":"eta","sec":10'),
      ]) {
        expect(
          () => UiPack.decode(invalid),
          throwsA(isA<PackFormatException>()),
        );
      }
    },
  );

  test(
    'file exchange is UTF-8, bounded and contains only the validated source',
    () async {
      final pack = UiPack.decode(source);
      expect(PackFiles.name(pack), 'yabus-test.metro-v1.json');
      expect(await PackFiles.read(PackFiles.file(pack)), pack.source);
      for (final bytes in [
        Uint8List(UiPack.maxBytes + 1),
        Uint8List.fromList([0x7b, 0xff, 0x7d]),
      ]) {
        await expectLater(
          PackFiles.read(XFile.fromData(bytes, name: 'bad.json')),
          throwsA(isA<PackFormatException>()),
        );
      }
    },
  );

  test(
    'Unicode, color, duplicate keys and integers have one wire contract',
    () {
      final pack = UiPack.decode(source);
      expect(pack.name.zh, '搭車 🚌');
      expect(
        pack.digest,
        '86e69e15767987d88beeabcfc853f6b5f78715ee5f349220c24f5fb7331cf5f5',
      );
      expect(
        UiPack.decode(source.replaceAll('\n', '\r\n')).digest,
        pack.digest,
      );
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
    final attempt = first.activation!;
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
              if (healthy) first.acknowledge(attempt);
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
