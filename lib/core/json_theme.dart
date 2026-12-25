import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

/// The look of the app, written by the rider as JSON.
///
/// Every key is optional: what a theme does not mention stays as it is. All
/// sections can be repeated inside `light` and `dark`, where they count for
/// that mode only. `docs/json-themes.md` describes the format.
class JsonTheme {
  const JsonTheme._({
    required this.names,
    required this.author,
    required this.light,
    required this.dark,
  });

  /// By language code. The empty code is for every language.
  final Map<String, String> names;
  final String author;
  final ThemeLook light;
  final ThemeLook dark;

  ThemeLook look(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  String nameFor(String languageCode) =>
      names[languageCode] ?? names[''] ?? names.values.firstOrNull ?? '';

  /// Reads [source]. Only text that is no JSON object gives no theme; anything
  /// else that is wrong is left out and told in the issues.
  static ({JsonTheme? theme, List<ThemeIssue> issues}) parse(String source) {
    final text = tidyThemeSource(source);
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (error) {
      final offset = (error.offset ?? text.length).clamp(0, text.length);
      return (
        theme: null,
        issues: [
          ThemeIssue(
            ThemeIssueKind.syntax,
            line: '\n'.allMatches(text.substring(0, offset)).length + 1,
          ),
        ],
      );
    }
    if (json is! Map<String, dynamic>) {
      return (
        theme: null,
        issues: const [ThemeIssue(ThemeIssueKind.syntax, line: 1)],
      );
    }
    final reader = _Reader(json);
    return (theme: reader.read(), issues: reader.issues);
  }
}

/// How the app looks in one mode. Null leaves a part to the app.
class ThemeLook {
  const ThemeLook({
    this.primary,
    this.onPrimary,
    this.background,
    this.surface,
    this.card,
    this.text,
    this.mutedText,
    this.border,
    this.error,
    this.headerColors,
    this.headerText,
    this.arriving,
    this.soon,
    this.normal,
    this.unknown,
    this.cardRadius,
    this.inputRadius,
    this.buttonRadius,
    this.timeRadius,
    this.borderWidth,
    this.font,
    this.bold,
    this.textSize,
    this.layout,
    this.header,
    this.rows,
    this.times,
    this.bar,
  });

  final Color? primary;
  final Color? onPrimary;
  final Color? background;

  /// Of menus, sheets and the bottom bar.
  final Color? surface;
  final Color? card;
  final Color? text;
  final Color? mutedText;
  final Color? border;
  final Color? error;

  /// From top to bottom.
  final List<Color>? headerColors;
  final Color? headerText;

  /// Of the time until a bus comes.
  final Color? arriving;
  final Color? soon;
  final Color? normal;
  final Color? unknown;

  final double? cardRadius;
  final double? inputRadius;
  final double? buttonRadius;
  final double? timeRadius;
  final double? borderWidth;

  final ThemeFont? font;
  final bool? bold;
  final double? textSize;

  final HomeLayout? layout;
  final HomeHeaderStyle? header;
  final HomeRowStyle? rows;
  final HomeTimeStyle? times;
  final HomeBarStyle? bar;

  bool get isListHome => layout == HomeLayout.list;

  /// The list goes on under a floating bar, and the cards end above a docked one.
  bool get hasFloatingBar =>
      (bar ?? (isListHome ? HomeBarStyle.floating : HomeBarStyle.docked)) ==
      HomeBarStyle.floating;

  /// For a bus that comes in [seconds], if the theme has a colour for that. A
  /// message, such as that the last bus has left, counts as no time.
  Color? timeColor(int? seconds, {bool hasMessage = false}) =>
      hasMessage || seconds == null
      ? unknown
      : seconds < 60
      ? arriving
      : seconds < 180
      ? soon
      : normal;
}

enum ThemeFont { system, serif, mono }

/// The front page of phones: cards under a title bar, or a plain list with a
/// tab for each group under a coloured header.
enum HomeLayout { classic, list }

enum HomeHeaderStyle { color, plain }

enum HomeRowStyle { flat, cards }

enum HomeTimeStyle { ring, filled, plain }

enum HomeBarStyle { floating, docked }

enum ThemeIssueKind {
  /// The text is no JSON at [ThemeIssue.line].
  syntax,

  /// Nothing is called [ThemeIssue.path]. [ThemeIssue.hint] may be meant.
  unknownKey,
  badColor,

  /// [ThemeIssue.hint] says what is possible.
  badValue,

  /// A colour uses the variable [ThemeIssue.hint], which is not in `vars`.
  unknownVariable,

  /// Could not be read on [ThemeIssue.hint], so another colour is used.
  lowContrast,
}

class ThemeIssue {
  const ThemeIssue(this.kind, {this.path = '', this.hint = '', this.line = 0});

  final ThemeIssueKind kind;

  /// Where it is, such as `dark.colors.primary`.
  final String path;
  final String hint;
  final int line;

  @override
  String toString() => '${kind.name} $path $hint $line'.trim();
}

/// What phones and chats do to JSON is undone, and what people are used to from
/// CSS and JavaScript is allowed: code fences, curly quotes, comments, and
/// commas after the last item. Lines stay where they are.
String tidyThemeSource(String source) {
  final text = tidyFence(source);
  final result = StringBuffer();
  var inText = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    final next = i + 1 < text.length ? text[i + 1] : '';
    if (inText) {
      if (char == r'\') {
        result.write('$char$next');
        i++;
        continue;
      }
      if (_quotes.contains(char)) {
        inText = false;
        result.write('"');
      } else {
        result.write(char);
      }
    } else if (_quotes.contains(char)) {
      inText = true;
      result.write('"');
    } else if (char == '/' && next == '/') {
      while (i + 1 < text.length && text[i + 1] != '\n') {
        i++;
      }
    } else if (char == '/' && next == '*') {
      final end = text.indexOf('*/', i + 2);
      final last = end < 0 ? text.length - 1 : end + 1;
      result.write('\n' * '\n'.allMatches(text.substring(i, last + 1)).length);
      i = last;
    } else if (char == ',' &&
        _commaBeforeEnd.matchAsPrefix(text, i + 1) != null) {
      continue;
    } else {
      result.write(char);
    }
  }
  return result.toString();
}

/// [source] without the ``` that chats put around code.
String tidyFence(String source) => source
    .replaceAll('\uFEFF', '')
    .replaceAll('\r\n', '\n')
    .replaceFirst(RegExp(r'^\s*```[a-zA-Z]*(?=\n)'), '')
    .replaceFirst(RegExp(r'```\s*$'), '');

const _quotes = {'"', '“', '”', '„', '＂'};
final _commaBeforeEnd = RegExp(r'(\s|//[^\n]*(\n|$)|/\*[\s\S]*?\*/)*[}\]]');

/// Between 1 and 21. Text needs about 4.5, and large text 3.
double contrastBetween(Color a, Color b) {
  final lights = [a.computeLuminance() + .05, b.computeLuminance() + .05];
  return lights.reduce(math.max) / lights.reduce(math.min);
}

/// The theme in [source], which is read once and then kept.
JsonTheme? jsonThemeOf(String source) {
  if (source.isEmpty) return null;
  if (_lastSource != source) {
    _lastTheme = JsonTheme.parse(source).theme;
    _lastSource = source;
  }
  return _lastTheme;
}

String? _lastSource;
JsonTheme? _lastTheme;

/// White on [ground] as long as that is easy to read, and black otherwise.
Color readableOn(Color ground) {
  const light = Color(0xFFFFFFFF), dark = Color(0xFF101416);
  final contrast = contrastBetween(ground, light);
  return contrast >= 4 || contrast >= contrastBetween(ground, dark)
      ? light
      : dark;
}

/// `#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`, `rgb(…)`, `rgba(…)` or `hsl(…)`.
Color? parseThemeColor(String text) {
  final value = text.trim().toLowerCase();
  final hex = RegExp(
    r'^#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$',
  ).firstMatch(value)?[1];
  if (hex != null) {
    final full = hex.length < 6
        ? [for (final digit in hex.split('')) '$digit$digit'].join()
        : hex;
    final number = int.parse(full.padRight(8, 'f'), radix: 16);
    // As in CSS, the last two digits are the opacity.
    return Color((number & 0xFF) << 24 | number >> 8);
  }
  final call = RegExp(r'^(rgb|hsl)a?\(([^)]*)\)$').firstMatch(value);
  if (call == null) return null;
  final parts = [
    for (final part in call[2]!.split(RegExp(r'[\s,/]+')))
      if (part.isNotEmpty)
        (
          double.tryParse(part.replaceAll(RegExp(r'(%|deg)$'), '')),
          part.endsWith('%'),
        ),
  ];
  if (parts.length < 3 || parts.length > 4) return null;
  if (parts.any((part) => part.$1 == null || !part.$1!.isFinite)) return null;
  double fraction(int index, double whole) =>
      (parts[index].$1! / (parts[index].$2 ? 100 : whole)).clamp(0, 1);
  final opacity = parts.length < 4 ? 1.0 : fraction(3, 1);
  if (call[1] == 'rgb') {
    return Color.from(
      alpha: opacity,
      red: fraction(0, 255),
      green: fraction(1, 255),
      blue: fraction(2, 255),
    );
  }
  final hue = parts[0].$1! % 360 / 30;
  final saturation = fraction(1, 100), lightness = fraction(2, 100);
  final reach = saturation * math.min(lightness, 1 - lightness);
  double channel(int offset) {
    final k = (offset + hue) % 12;
    return lightness -
        reach * math.max(-1, math.min(math.min(k - 3, 9 - k), 1));
  }

  return Color.from(
    alpha: opacity,
    red: channel(0),
    green: channel(8),
    blue: channel(4),
  );
}

const _colorKeys = [
  'primary',
  'onPrimary',
  'background',
  'surface',
  'card',
  'text',
  'mutedText',
  'border',
  'error',
];

/// Every section with its keys.
const themeSections = <String, List<String>>{
  'colors': _colorKeys,
  'header': ['background', 'text'],
  'times': ['arriving', 'soon', 'normal', 'unknown'],
  'radius': ['card', 'input', 'button', 'time'],
  'borders': ['width'],
  'text': ['font', 'weight', 'size'],
  'home': ['layout', 'header', 'rows', 'times', 'bar'],
};

class _Reader {
  _Reader(this.json);

  final Map<String, dynamic> json;
  final issues = <ThemeIssue>[];
  final _variables = <String, String>{};

  JsonTheme read() {
    _checkKeys(json, '', [
      'name',
      'author',
      'vars',
      ...themeSections.keys,
      'light',
      'dark',
    ]);
    if (json['vars'] case final Map<String, dynamic> variables) {
      for (final MapEntry(:key, :value) in variables.entries) {
        if (value is String) {
          _variables[key] = value;
        } else {
          issues.add(ThemeIssue(ThemeIssueKind.badColor, path: 'vars.$key'));
        }
      }
    }
    final light = _look('light');
    final dark = _look('dark');
    // What is wrong in the part for both modes is wrong once.
    final seen = <String>{};
    issues.retainWhere((issue) => seen.add('$issue'));
    return JsonTheme._(
      names: switch (json['name']) {
        final String name => {'': _short(name)},
        final Map<String, dynamic> names => {
          for (final MapEntry(:key, :value) in names.entries)
            if (value is String) key: _short(value),
        },
        _ => const {},
      },
      author: switch (json['author']) {
        final String author => _short(author),
        _ => '',
      },
      light: light,
      dark: dark,
    );
  }

  static String _short(String text) => String.fromCharCodes(
    text.trim().replaceAll(RegExp(r'\s+'), ' ').runes.take(40),
  );

  void _checkKeys(Map<String, dynamic> map, String path, List<String> known) {
    for (final key in map.keys) {
      // JSON has no comments, so people write them as "_note".
      if (known.contains(key) || key.startsWith('_')) continue;
      issues.add(
        ThemeIssue(
          ThemeIssueKind.unknownKey,
          path: '$path$key',
          hint: _nearest(key, known) ?? '',
        ),
      );
    }
  }

  /// The value of [key] in [section], for [mode] if there is one of its own.
  (Object, String)? _find(String mode, String section, String key) {
    for (final (map, path) in [
      if (json[mode] case final Map<String, dynamic> own) (own, '$mode.'),
      (json, ''),
    ]) {
      if (map[section] case final Map<String, dynamic> values) {
        if (values[key] case final Object value) {
          return (value, '$path$section.$key');
        }
      }
    }
    return null;
  }

  Color? _toColor(Object value, String path) {
    var text = value;
    // A variable may stand for another one.
    for (var i = 0; i < 8 && text is String && text.startsWith(r'$'); i++) {
      final name = text.substring(1);
      if (_variables[name] case final next?) {
        text = next;
      } else {
        issues.add(
          ThemeIssue(ThemeIssueKind.unknownVariable, path: path, hint: name),
        );
        return null;
      }
    }
    final color = text is String ? parseThemeColor(text) : null;
    if (color == null) {
      issues.add(ThemeIssue(ThemeIssueKind.badColor, path: path));
    }
    return color;
  }

  ThemeLook _look(String mode) {
    if (json[mode] case final Map<String, dynamic> own) {
      _checkKeys(own, '$mode.', themeSections.keys.toList());
    }
    for (final MapEntry(key: section, value: keys) in themeSections.entries) {
      for (final (map, path) in [
        (json, ''),
        if (json[mode] case final Map<String, dynamic> own) (own, '$mode.'),
      ]) {
        switch (map[section]) {
          case final Map<String, dynamic> values:
            _checkKeys(values, '$path$section.', keys);
          case null:
            break;
          default:
            issues.add(
              ThemeIssue(
                ThemeIssueKind.badValue,
                path: '$path$section',
                hint: '{ … }',
              ),
            );
        }
      }
    }

    Color? color(String section, String key) =>
        switch (_find(mode, section, key)) {
          (final value, final path) => _toColor(value, path),
          null => null,
        };
    // A ground that lets something through would make everything unreadable.
    Color? ground(String key) => color('colors', key)?.withValues(alpha: 1);
    double? number(String section, String key, double min, double max) {
      final found = _find(mode, section, key);
      if (found == null) return null;
      final (value, path) = found;
      if (value is num && value >= min && value <= max) return value.toDouble();
      issues.add(
        ThemeIssue(
          ThemeIssueKind.badValue,
          path: path,
          hint: '${_plain(min)}–${_plain(max)}',
        ),
      );
      return null;
    }

    T? choice<T>(String section, String key, Map<String, T> options) {
      final found = _find(mode, section, key);
      if (found == null) return null;
      final (value, path) = found;
      if (options[value] case final option?) return option;
      issues.add(
        ThemeIssue(
          ThemeIssueKind.badValue,
          path: path,
          hint: options.keys.join(' / '),
        ),
      );
      return null;
    }

    /// [wanted] if it can be read on all [grounds], and null otherwise.
    Color? readable(
      Color? wanted,
      String section,
      String key,
      Map<String, Color?> grounds, {
      double atLeast = 3,
    }) {
      if (wanted == null) return null;
      for (final MapEntry(key: name, value: ground) in grounds.entries) {
        if (ground == null) continue;
        final seen = Color.alphaBlend(wanted, ground);
        if (contrastBetween(seen, ground) >= atLeast) continue;
        issues.add(
          ThemeIssue(
            ThemeIssueKind.lowContrast,
            path: _find(mode, section, key)!.$2,
            hint: name,
          ),
        );
        return null;
      }
      return wanted;
    }

    final primary = ground('primary');
    final background = ground('background');
    final page =
        background ??
        (mode == 'dark' ? const Color(0xFF111416) : const Color(0xFFF5F7F2));
    final text = readable(color('colors', 'text'), 'colors', 'text', {
      'colors.background': page,
    });
    // The same text is on the page, the cards and the menus.
    final written = {'colors.text': text ?? readableOn(page)};
    final card = readable(ground('card'), 'colors', 'card', written);
    final surface = readable(ground('surface'), 'colors', 'surface', written);
    final grounds = {
      'colors.background': page,
      'colors.card': card,
      'colors.surface': surface,
    };
    Color? time(String key) => readable(
      color('times', key)?.withValues(alpha: 1),
      'times',
      key,
      {'colors.background': page, 'colors.card': card},
      atLeast: 2,
    );
    final headerColors = switch (_find(mode, 'header', 'background')) {
      (final List<dynamic> list, final path) when list.isNotEmpty => [
        for (final (index, value) in list.take(6).indexed)
          ?_toColor(value as Object? ?? '', '$path[$index]'),
      ],
      (final value, final path) => [?_toColor(value, path)],
      null => const <Color>[],
    }.map((color) => color.withValues(alpha: 1)).toList();

    return ThemeLook(
      primary: primary,
      onPrimary: readable(color('colors', 'onPrimary'), 'colors', 'onPrimary', {
        'colors.primary': primary,
      }),
      background: background,
      surface: surface,
      card: card,
      text: text,
      mutedText: readable(
        color('colors', 'mutedText'),
        'colors',
        'mutedText',
        grounds,
        atLeast: 2.5,
      ),
      border: color('colors', 'border'),
      error: color('colors', 'error'),
      headerColors: headerColors.isEmpty ? null : headerColors,
      headerText: readable(color('header', 'text'), 'header', 'text', {
        for (final (index, color) in headerColors.indexed)
          'header.background[$index]': color,
      }),
      arriving: time('arriving'),
      soon: time('soon'),
      normal: time('normal'),
      unknown: time('unknown'),
      cardRadius: number('radius', 'card', 0, 40),
      inputRadius: number('radius', 'input', 0, 40),
      buttonRadius: number('radius', 'button', 0, 40),
      timeRadius: number('radius', 'time', 0, 40),
      borderWidth: number('borders', 'width', 0, 4),
      font: choice('text', 'font', ThemeFont.values.asNameMap()),
      bold: choice('text', 'weight', const {'normal': false, 'bold': true}),
      textSize: number('text', 'size', .8, 1.4),
      layout: choice('home', 'layout', HomeLayout.values.asNameMap()),
      header: choice('home', 'header', HomeHeaderStyle.values.asNameMap()),
      rows: choice('home', 'rows', HomeRowStyle.values.asNameMap()),
      times: choice('home', 'times', HomeTimeStyle.values.asNameMap()),
      bar: choice('home', 'bar', HomeBarStyle.values.asNameMap()),
    );
  }

  static String _plain(double value) =>
      value == value.roundToDouble() ? '${value.round()}' : '$value';

  /// The key that was probably meant, if any is close.
  static String? _nearest(String key, List<String> known) {
    final wanted = key.toLowerCase();
    String? best;
    var fewest = math.max(2, wanted.length ~/ 3) + 1;
    for (final candidate in known) {
      final edits = _edits(wanted, candidate.toLowerCase());
      if (edits < fewest) {
        fewest = edits;
        best = candidate;
      }
    }
    return best;
  }

  static int _edits(String a, String b) {
    var last = [for (var i = 0; i <= b.length; i++) i];
    for (var i = 0; i < a.length; i++) {
      final row = [i + 1];
      for (var j = 0; j < b.length; j++) {
        row.add(
          [
            row[j] + 1,
            last[j + 1] + 1,
            last[j] + (a[i] == b[j] ? 0 : 1),
          ].reduce(math.min),
        );
      }
      last = row;
    }
    return last.last;
  }
}
