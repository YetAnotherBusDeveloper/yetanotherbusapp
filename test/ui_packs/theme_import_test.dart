import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/readability.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_sample.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_theme.dart';
import 'package:taiwanbus_flutter/widgets/eta_badge.dart';

import 'fixtures.dart';

// Data-only fixtures from PR #178, 22a6c40:lib/core/theme_skins.dart. No
// second theme engine, network services or private assets in the app bundle.
Map<String, dynamic> _themes() =>
    jsonDecode(File('test/fixtures/pr178_themes.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'all seven PR #178 skins become strict, self-contained v1 documents',
    () {
      final originals = _themes();
      expect(originals, hasLength(7));
      final ids = <String>{};
      for (final entry in originals.entries) {
        final raw = jsonEncode(entry.value);
        final imported = PackImport.parse(raw);
        final pack = imported.pack;
        expect(ids.add(pack.id), isTrue);
        expect(imported.convertedTheme, isTrue);
        expect(pack.hasDepartures, isTrue);
        expect(pack.name.zh, entry.value['name']['zh']);
        expect(pack.name.en, entry.value['name']['en']);
        expect(UiPack.decode(pack.source).source, pack.source);
        expect(pack.source, isNot(contains(r'$pink')));
        expect(PackImport.parse(pack.source).convertedTheme, isFalse);
        expect(() => UiPack.decode(raw), throwsA(isA<PackFormatException>()));
        for (final base in [ThemeData.light(), ThemeData.dark()]) {
          final theme = pack.theme.resolve(base);
          final colors = theme.colorScheme;
          expect(theme.brightness, base.brightness);
          expect(
            colorContrast(colors.onPrimary, colors.primary),
            greaterThanOrEqualTo(4.5),
          );
          for (final surface in [
            theme.scaffoldBackgroundColor,
            colors.surface,
          ]) {
            for (final text in [
              colors.onSurface,
              colors.onSurfaceVariant,
              colors.primary,
            ]) {
              expect(
                colorContrast(text, surface),
                greaterThanOrEqualTo(4.5),
                reason: entry.key,
              );
            }
          }
          final ink = theme.extension<PackInk>()!;
          for (final color in ink.header) {
            expect(
              colorContrast(ink.headerText, color),
              greaterThanOrEqualTo(4.5),
            );
          }
        }
      }
      UiPack from(String key) =>
          PackImport.parse(jsonEncode(originals[key])).pack;
      PackDepartures row(String key) =>
          from(key).pages.single.blocks.whereType<PackDepartures>().single;
      expect(row('list').times, DepartureTimeStyle.ring);
      expect(row('list').layout, DepartureLayout.lines);
      expect(row('nightMarket').times, DepartureTimeStyle.filled);
      expect(row('paper').times, DepartureTimeStyle.plain);
      expect(from('paper').theme.font, PackFont.serif);
      expect(from('terminal').theme.font, PackFont.mono);
      expect(from('bold').theme.scale, 115);
      expect(
        from('nightMarket').theme.dark!.colors[PackColor.primary],
        0xffff4fa3,
      );
      expect(
        from(
          'nightMarket',
        ).theme.resolve(ThemeData.dark()).extension<PackInk>()!.header,
        hasLength(2),
      );
    },
  );

  test(
    'editor cleans delimited chat text, comments and trailing commas without touching literals',
    () {
      const chat = '''
```json
{
  // comments
  “name”: "The “late” bus // 42, }",
  "home": {"layout":"list", /* also
     a comment */},
  "vars": {"first":"\\u0024next", "next": "#fa3"},
  "colors": {"primary":"\\u0024first", "background":"rgb(250, 245, 238)"},
  "dark": {"colors":{"primary":"hsl(120 100% 25%)","background":"#1234"}},
}
```
''';
      final converted = PackImport.parse(chat);
      expect(converted.cleaned, isTrue);
      expect(converted.pack.name.en, 'The “late” bus // 42, }');
      final theme = converted.pack.theme;
      expect(theme.light!.colors[PackColor.primary], 0xffffaa33);
      expect(theme.light!.colors[PackColor.background], 0xfffaf5ee);
      expect(theme.dark!.colors[PackColor.primary], 0xff008000);
      expect(theme.dark!.colors[PackColor.background], 0xff112233);
      final strict = fixture();
      final cleaned = PackImport.parse('```json\n${strict.source}\n```');
      expect(cleaned.pack.source, strict.source);
      expect(cleaned.convertedTheme, isFalse);
    },
  );

  test('a malformed v1 pack cannot fall back to a legacy theme', () {
    for (final raw in [
      '{"theme": {}, "home": {"layout":"list"}}',
      '{"schema":2,"home":{}}',
      '{"pages":[],"colors":{}}',
      '{"id":"unknown","colors":{}}',
      '{"home": {"layout": "list","onLoad":"nearby"}}',
      '{"home": {"layout": "list"},"events":[]}',
      r'{"colors":{"primary":"$x"},"vars":{"x":"$y","y":"$x"}}',
      r'{"colors":{"primary":"$unknown"}}',
      '{"colors":{"primary":"url(...)"},"home":{}}',
      '{"header":{"background":[]}}',
      '{"colors":{},"colors":{}}',
      '{"colors":{},"dark":{"home":{"rows":"unknown"}}}',
      '{"home":{},"text":{"size":1e999}}',
      '{"name":1e999,"home":{}}',
      '{"version":${'9' * 600},"schema":1}',
      '{"home":{} /* no end }',
      '{"schema":1,"author":"test"}',
      '{}',
    ]) {
      expect(() => PackImport.parse(raw), throwsA(isA<PackFormatException>()));
    }
  });

  test(
    'editor diagnostics use line numbers and only suggest known field names',
    () {
      expect(
        () => PackImport.parse('{\n"name":"test"\n"home":{}}'),
        throwsA(isA<PackFormatException>().having((e) => e.line, 'line', 3)),
      );
      expect(
        () => PackImport.parse('{"colors":{"primry":"#fff"}}'),
        throwsA(
          isA<PackFormatException>().having((e) => e.hint, 'hint', 'primary'),
        ),
      );
      expect(
        () => PackImport.parse(jsonEncode({...document(), 'tehme': {}})),
        throwsA(
          isA<PackFormatException>().having((e) => e.hint, 'hint', 'theme'),
        ),
      );
    },
  );

  test(
    'unsafe foregrounds or gradients fall back; dark AMOLED stays black',
    () {
      final pack = PackImport.parse('''
      {"colors":{"background":"#fff","text":"#eee","primary":"#fff","card":"#000"},
       "header":{"background":["#000","#fff"],"text":"#999"},
       "dark":{"colors":{"background":"#040506"}}}
    ''').pack;
      final theme = pack.theme.resolve(ThemeData.light());
      expect(theme.extension<PackInk>()!.header, isEmpty);
      expect(
        colorContrast(
          theme.colorScheme.onSurface,
          theme.scaffoldBackgroundColor,
        ),
        greaterThanOrEqualTo(4.5),
      );
      final amoled = ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.black,
      );
      expect(pack.theme.resolve(amoled).scaffoldBackgroundColor, Colors.black);
    },
  );

  test(
    'drafts survive normal and local rewrites without joining preferences',
    () async {
      const prior = '{"colors":{"primary":"#0ba"}}';
      const other = '{"text":{"font":"mono"}}';
      SharedPreferences.setMockInitialValues({
        'app_settings': jsonEncode({
          'themeSource': prior,
          'ownThemes': [prior, other, '{'],
        }),
        'app_settings_last_modified_at_ms': 99,
      });
      final storage = StorageService();
      final settings = await storage.loadSettings();
      expect(settings.toJson(), isNot(contains('themeSource')));
      expect(settings.toJson(), isNot(contains('ownThemes')));
      await storage.saveLocalSettings(settings);
      expect(await storage.loadSettingsLastModifiedAtMs(), 99);
      await StorageService().saveSettings(settings, modifiedAtMs: 100);
      expect(await storage.loadPriorThemeSources(), [prior, other, '{']);
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString('app_settings')!);
      expect(raw['themeSource'], prior);
      expect(raw['ownThemes'], [prior, other, '{']);
    },
  );

  for (final entry in _themes().entries) {
    testWidgets(
      'renders ${entry.key} at both brightnesses on a narrow display',
      (tester) async {
        final pack = PackImport.parse(jsonEncode(entry.value)).pack;
        tester.view
          ..physicalSize = const Size(320, 568)
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final brightness in Brightness.values) {
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: PackSample(
                  pack: pack,
                  open: (_) {},
                  empty: false,
                  brightness: brightness,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.drag(find.byType(ListView).first, const Offset(0, -260));
          await tester.pumpAndSettle();
          expect(find.byType(EtaBadge), findsWidgets);
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
