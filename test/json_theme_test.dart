import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/app/app_theme.dart';
import 'package:taiwanbus_flutter/core/json_theme.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/theme_skins.dart';

JsonTheme _theme(String source) => JsonTheme.parse(source).theme!;

List<String> _issues(String source) => [
  for (final issue in JsonTheme.parse(source).issues) '$issue',
];

ThemeData _data(String source, [Brightness mode = Brightness.light]) =>
    buildAppTheme(
      mode,
      settings: AppSettings.defaults().copyWith(themeSource: source),
    );

void main() {
  group('colours', () {
    test('are written as in CSS', () {
      expect(parseThemeColor('#0B7285'), const Color(0xFF0B7285));
      expect(parseThemeColor('#fa3'), const Color(0xFFFFAA33));
      expect(parseThemeColor('#11223380'), const Color(0x80112233));
      expect(parseThemeColor('#1238'), const Color(0x88112233));
      expect(
        parseThemeColor('rgb(255, 0, 128)')!.toARGB32(),
        const Color(0xFFFF0080).toARGB32(),
      );
      expect(
        parseThemeColor('rgba(255 0 0 / 50%)')!.toARGB32(),
        const Color(0x80FF0000).toARGB32(),
      );
      expect(
        parseThemeColor('hsl(120, 100%, 25%)')!.toARGB32(),
        const Color(0xFF008000).toARGB32(),
      );
    });

    test('that are none give nothing', () {
      for (final text in ['', 'red', '#12', '#12345', 'rgb(1,2)', '#ggg']) {
        expect(parseThemeColor(text), isNull, reason: text);
      }
    });
  });

  group('reading', () {
    test('forgives what chats and phones do to JSON', () {
      final theme = _theme('''
```json
{
  // a comment
  “name”: "Mine", /* and
  another */
  "colors": { "primary": "#112233", },
}
```''');
      expect(theme.nameFor('en'), 'Mine');
      expect(theme.light.primary, const Color(0xFF112233));
    });

    test('keeps slashes and commas inside text', () {
      expect(_theme('{"name": "a // b, }"}').nameFor('zh'), 'a // b, }');
    });

    test('tells the line of a mistake', () {
      final (:theme, :issues) = JsonTheme.parse(
        '{\n  "name": "x"\n  "a": 1\n}',
      );
      expect(theme, isNull);
      expect(issues.single.kind, ThemeIssueKind.syntax);
      expect(issues.single.line, 3);
      expect(JsonTheme.parse('[1]').theme, isNull);
      expect(JsonTheme.parse('').theme, isNull);
    });

    test('keeps the rest of a theme with mistakes', () {
      const source = '''
{
  "colours": {},
  "colors": { "primry": "#fff", "primary": "blue", "border": "#123456" },
  "radius": { "card": 99 },
  "home": { "rows": "tiles" },
  "header": { "background": "\$none" }
}''';
      expect(_issues(source), [
        'unknownKey colours colors 0',
        'unknownKey colors.primry primary 0',
        'badColor colors.primary  0',
        'unknownVariable header.background none 0',
        'badValue radius.card 0–40 0',
        'badValue home.rows flat / cards 0',
      ]);
      expect(_theme(source).light.border, const Color(0xFF123456));
      expect(_theme(source).light.cardRadius, isNull);
    });

    test('variables may use others, but not in a circle', () {
      final theme = _theme(
        r'{"vars": {"a": "$b", "b": "#010203", "c": "$c"},'
        r'"colors": {"primary": "$a", "border": "$c"}}',
      );
      expect(theme.light.primary, const Color(0xFF010203));
      expect(theme.light.border, isNull);
    });

    test('a mode has its own values, and shares the others', () {
      final theme = _theme(
        '{"colors": {"primary": "#111111", "border": "#222222"},'
        '"dark": {"colors": {"primary": "#eeeeee"}, "radius": {"card": 3}}}',
      );
      expect(theme.light.primary, const Color(0xFF111111));
      expect(theme.dark.primary, const Color(0xFFEEEEEE));
      expect(theme.dark.border, const Color(0xFF222222));
      expect(theme.light.cardRadius, isNull);
      expect(theme.dark.cardRadius, 3);
    });

    test('strange values break nothing', () {
      for (final source in [
        '{"name": 3, "vars": [], "colors": 1, "light": "x", "dark": null}',
        '{"header": {"background": [null, 1, {}]}, "times": {"soon": []}}',
        '{"vars": {"a": 1}, "colors": {"primary": "\$a"}}',
        '{"header": {"background": []}, "text": {"size": 1e999}}',
      ]) {
        _theme(source);
        _data(source);
        _data(source, Brightness.dark);
      }
    });
  });

  group('text that cannot be read', () {
    test('is not used', () {
      const source = '{"colors": {"background": "#ffffff", "text": "#f0f0f0"}}';
      expect(_issues(source), ['lowContrast colors.text colors.background 0']);
      expect(
        _data(source).colorScheme.onSurface.computeLuminance(),
        lessThan(.1),
      );
    });

    test('is found on the page of the app too', () {
      // Black is fine by day, but there is no light page at night.
      final theme = _theme('{"colors": {"text": "#000000"}}');
      expect(theme.light.text, Colors.black);
      expect(theme.dark.text, isNull);
    });

    test('takes a card with it that does not go with the page', () {
      final theme = _theme('{"colors": {"card": "#ffffff"}}');
      expect(theme.light.card, Colors.white);
      expect(theme.dark.card, isNull);
    });

    test('is made readable on buttons', () {
      expect(
        _data('{"colors": {"primary": "#ffee00"}}').colorScheme.onPrimary,
        isNot(Colors.white),
      );
    });
  });

  group('the theme of the app', () {
    test('is as before without one', () {
      final theme = _data('');
      expect(theme.scaffoldBackgroundColor, const Color(0xFFF5F7F2));
      expect(theme.cardTheme.color, theme.colorScheme.surface);
      expect(
        (theme.cardTheme.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(24),
      );
      expect(theme.look.rows, isNull);
      expect(_data('no json').scaffoldBackgroundColor, const Color(0xFFF5F7F2));
    });

    test('follows the page, not the phone', () {
      final theme = _data(
        '{"colors": {"background": "#ffffff"}}',
        Brightness.dark,
      );
      expect(theme.brightness, Brightness.light);
      expect(
        theme.appBarTheme.systemOverlayStyle!.statusBarIconBrightness,
        Brightness.dark,
      );
    });

    test('takes radius, lines, weight and font', () {
      final theme = _data(
        '{"radius": {"card": 2, "button": 3}, "borders": {"width": 0},'
        '"text": {"weight": "bold", "font": "mono"}}',
      );
      final shape = theme.cardTheme.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(2));
      expect(shape.side, BorderSide.none);
      expect(theme.textTheme.bodyMedium!.fontWeight, FontWeight.w600);
      expect(theme.textTheme.bodyMedium!.fontFamily, 'monospace');
      expect(
        theme.filledButtonTheme.style!.shape!.resolve({}),
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      );
    });

    test('colours the times', () {
      final look = _theme(
        '{"times": {"arriving": "#aa0000", "unknown": "#555555"}}',
      ).light;
      expect(look.timeColor(20), const Color(0xFFAA0000));
      expect(look.timeColor(100), isNull);
      expect(look.timeColor(null), const Color(0xFF555555));
      expect(look.timeColor(20, hasMessage: true), const Color(0xFF555555));
    });
  });

  test('settings keep themes', () {
    final settings = AppSettings.defaults().copyWith(
      themeSource: '{}',
      ownThemes: ['{}', '{"name": "b"}'],
    );
    final read = AppSettings.fromJson(settings.toJson());
    expect(read.themeSource, '{}');
    expect(read.ownThemes, ['{}', '{"name": "b"}']);
    final old = AppSettings.defaults().toJson()
      ..remove('themeSource')
      ..remove('ownThemes');
    expect(AppSettings.fromJson(old).themeSource, isEmpty);
    expect(AppSettings.fromJson(old).ownThemes, isEmpty);
  });

  test('every skin is right, named, and readable in both modes', () {
    final names = <String>{};
    for (final source in [...themeSkins, themeStarter]) {
      final (:theme, :issues) = JsonTheme.parse(source);
      expect(issues, isEmpty, reason: source);
      expect(names.add(theme!.nameFor('zh')), isTrue);
      expect(theme.nameFor('en'), isNotEmpty);
      for (final mode in Brightness.values) {
        final data = _data(source, mode);
        final colors = data.colorScheme;
        expect(data.brightness, mode);
        for (final ground in [
          data.scaffoldBackgroundColor,
          data.cardTheme.color!,
          colors.surfaceContainerHigh,
        ]) {
          for (final (text, least) in [
            (colors.onSurface, 7.0),
            (colors.onSurfaceVariant, 4.5),
            (colors.primary, 4.0),
          ]) {
            expect(
              contrastBetween(text, ground),
              greaterThan(least),
              reason: '${theme.nameFor('en')} $mode $text on $ground',
            );
          }
        }
        expect(
          contrastBetween(
            colors.onSecondaryContainer,
            colors.secondaryContainer,
          ),
          greaterThan(4.5),
          reason: '${theme.nameFor('en')} $mode',
        );
        for (final seconds in [20, 100, 900]) {
          final color = data.look.timeColor(seconds) ?? colors.primary;
          expect(
            contrastBetween(color, readableOn(color)),
            greaterThanOrEqualTo(4),
            reason: '${theme.nameFor('en')} $mode $seconds',
          );
        }
      }
    }
  });

  test('the list of options is right and complete', () {
    for (final language in ['zh', 'en']) {
      final text = themeReference(language);
      expect(JsonTheme.parse(text).issues, isEmpty, reason: language);
      for (final MapEntry(key: section, value: keys) in themeSections.entries) {
        expect(text, contains('"$section": {'));
        for (final key in keys) {
          expect(text, contains('"$key":'), reason: '$section.$key');
        }
      }
    }
  });
}
