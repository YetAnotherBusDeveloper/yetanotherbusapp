import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/app_theme.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/json_theme.dart';
import 'package:taiwanbus_flutter/core/theme_skins.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/home_classic_view.dart';
import 'package:taiwanbus_flutter/screens/home_favorites_view.dart';
import 'package:taiwanbus_flutter/screens/home_screen.dart';
import 'package:taiwanbus_flutter/screens/theme_editor_screen.dart';
import 'package:taiwanbus_flutter/screens/themes_screen.dart';

import 'support/ad_test_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String? clipboard;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          if (call.method == 'Clipboard.getData') return {'text': clipboard};
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  Future<AppController> pumpThemes(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = await createAdTestController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildAppTheme(
              Brightness.light,
              settings: controller.settings,
            ),
            home: const ThemesScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  ThemeData themeOf(WidgetTester tester, Type screen) =>
      Theme.of(tester.element(find.byType(screen)));

  Future<void> openEditor(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('create-theme')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-theme')));
    await tester.pumpAndSettle();
  }

  final json = find.byKey(const ValueKey('theme-json'));
  final save = find.byKey(const ValueKey('save-theme'));

  testWidgets('a tap puts a skin on, and YABus takes it off', (tester) async {
    final controller = await pumpThemes(tester);
    await tester.tap(find.text('Night Market').hitTestable());
    // Only the picture is for tapping.
    expect(controller.settings.themeSource, isEmpty);

    await tester.tap(find.bySemanticsLabel('Night Market'));
    await tester.pumpAndSettle();
    expect(controller.settings.themeSource, themeSkins[1]);
    expect(
      themeOf(tester, ThemesScreen).scaffoldBackgroundColor,
      const Color(0xFFFFF1F8),
    );

    await tester.tap(find.bySemanticsLabel('YABus'));
    await tester.pumpAndSettle();
    expect(controller.settings.themeSource, isEmpty);
    expect(
      themeOf(tester, ThemesScreen).scaffoldBackgroundColor,
      const Color(0xFFF5F7F2),
    );
  });

  testWidgets('a theme chooses the front page', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = await createAdTestController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppControllerScope(
        controller: controller,
        child: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildAppTheme(
              Brightness.light,
              settings: controller.settings,
            ),
            home: const HomeScreen(),
          ),
        ),
      ),
    );
    Future<void> use(String source) async {
      await controller.useTheme(source);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // As on GitHub, until somebody chooses something else.
    expect(find.byType(HomeClassicView), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
    await use(themeSkins.first);
    expect(find.byType(HomeFavoritesView), findsOneWidget);
    expect(find.byType(HomeClassicView), findsNothing);
    expect(find.byType(AppBar), findsNothing);
    await use(
      '{"home": {"bar": "floating"}, "header": {"background": "#102030"}}',
    );
    final bar = tester.getRect(find.byType(AppBar));
    final ground = find.descendant(
      of: find.byType(AppBar),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            (widget.decoration as BoxDecoration).gradient != null,
      ),
    );
    expect(tester.getRect(ground), bar);
    await use('');
    expect(ground, findsNothing);
    expect(find.byType(HomeClassicView), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('one can write a theme, use it, change it and delete it', (
    tester,
  ) async {
    final controller = await pumpThemes(tester);
    await openEditor(tester);
    await tester.enterText(
      json,
      '{"name": "Mine", "colors": {"primary": "#aa0000"}}',
    );
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(ThemeEditorScreen), findsNothing);
    expect(controller.settings.ownThemes, hasLength(1));
    expect(
      themeOf(tester, ThemesScreen).colorScheme.primary,
      const Color(0xFFAA0000),
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('My themes'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('theme-menu-Mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(json, '{"name": "Mine 2"}');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(controller.settings.ownThemes, ['{"name": "Mine 2"}']);
    expect(controller.settings.themeSource, '{"name": "Mine 2"}');

    await tester.tap(find.byKey(const ValueKey('theme-menu-Mine 2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(controller.settings.ownThemes, isEmpty);
    expect(controller.settings.themeSource, isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(controller.settings.ownThemes, ['{"name": "Mine 2"}']);
    expect(controller.settings.themeSource, '{"name": "Mine 2"}');
  });

  testWidgets('a mistake is told, and cannot be saved', (tester) async {
    await pumpThemes(tester);
    await openEditor(tester);
    final before = tester
        .widget<ThemePreview>(find.byType(ThemePreview))
        .source;
    await tester.enterText(json, '{\n"name": \n}');
    await tester.pump();
    expect(find.text('Line 3: this is not valid JSON.'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    // The picture stays at what could be read last.
    expect(
      tester.widget<ThemePreview>(find.byType(ThemePreview)).source,
      before,
    );

    await tester.enterText(json, '{"colors": {"primry": "#fff"}}');
    await tester.pump();
    expect(find.textContaining('Did you mean primary?'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

    await tester.enterText(json, 'x' * (AppController.maxThemeLength + 1));
    await tester.pump();
    expect(find.text('This is too long for a theme.'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
  });

  testWidgets('a theme from a chat can be pasted', (tester) async {
    final controller = await pumpThemes(tester);
    await openEditor(tester);
    clipboard = '```json\n{"name": "From Nicko"}\n```';
    await tester.tap(find.byTooltip('Paste'));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(controller.settings.ownThemes.single, '{"name": "From Nicko"}');
  });

  testWidgets('pasting first cannot save broken JSON over a theme', (
    tester,
  ) async {
    final controller = await pumpThemes(tester);
    await controller.saveOwnTheme('{"name": "Mine"}');
    await tester.pumpAndSettle();
    Future<void> edit() async {
      await tester.tap(find.byKey(const ValueKey('theme-menu-Mine')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
    }

    await edit();
    clipboard = '{';
    await tester.tap(find.byTooltip('Paste'));
    await tester.pump();
    expect(find.text('Line 1: this is not valid JSON.'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    // The preview follows a paste at once too.
    clipboard = '{"name": "Pasted"}';
    await tester.tap(find.byTooltip('Paste'));
    await tester.pump();
    expect(
      tester.widget<ThemePreview>(find.byType(ThemePreview)).source,
      '{"name": "Pasted"}',
    );
    expect(controller.settings.ownThemes, ['{"name": "Mine"}']);
  });

  testWidgets('a full list takes no new theme, but changes', (tester) async {
    final controller = await pumpThemes(tester);
    for (var i = 0; i < AppController.maxOwnThemes; i++) {
      await controller.saveOwnTheme('{"name": "T$i"}');
    }
    final themes = controller.settings.ownThemes;
    await controller.saveOwnTheme('{"name": "One more"}');
    expect(controller.settings.ownThemes, themes);
    await tester.pumpAndSettle();
    await openEditor(tester);
    expect(find.textContaining('You already have 30 themes'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await controller.saveOwnTheme('{"name": "New"}', replaced: themes[3]);
    expect(controller.settings.ownThemes, hasLength(themes.length));
    expect(controller.settings.ownThemes[3], '{"name": "New"}');
  });

  testWidgets('leaving asks only after a change', (tester) async {
    final controller = await pumpThemes(tester);
    await openEditor(tester);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(ThemeEditorScreen), findsNothing);

    await tester.tap(find.byKey(const ValueKey('create-theme')));
    await tester.pumpAndSettle();
    await tester.enterText(json, '{}');
    await tester.pump();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byType(ThemeEditorScreen), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(ThemeEditorScreen), findsNothing);
    expect(controller.settings.ownThemes, isEmpty);
  });

  testWidgets('a skin can be copied', (tester) async {
    await pumpThemes(tester);
    await tester.tap(find.byKey(const ValueKey('theme-menu-Night Market')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy JSON'));
    await tester.pumpAndSettle();
    expect(JsonTheme.parse(clipboard!).theme!.nameFor('en'), 'Night Market');
  });

  test('themes do not mark the settings as changed for the sync', () async {
    final controller = await createAdTestController();
    addTearDown(controller.dispose);
    await controller.updateUseAmoledDark(true);
    Future<int?> modifiedAt() async => (await SharedPreferences.getInstance())
        .getInt('app_settings_last_modified_at_ms');
    final before = await modifiedAt();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await controller.useTheme(themeSkins.first);
    await controller.saveOwnTheme('{}');
    await controller.removeOwnTheme('{}');
    expect(before, isNotNull);
    expect(await modifiedAt(), before);
  });

  test('themes outlast the app', () async {
    final controller = await createAdTestController();
    addTearDown(controller.dispose);
    await controller.saveOwnTheme('{"name": "a"}');
    await controller.useTheme(themeSkins[2]);
    final next = await createAdTestController();
    addTearDown(next.dispose);
    await next.initializeForFirstFrame();
    expect(next.settings.themeSource, themeSkins[2]);
    expect(next.settings.ownThemes, ['{"name": "a"}']);
  });
}
