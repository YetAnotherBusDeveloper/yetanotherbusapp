part of 'pack.dart';

/// Authoring adapter only. Catalog, installed records, exports and the
/// renderer never accept a second dialect. See docs/ui-packs/pr-178.md.
final class PackImport {
  const PackImport._(
    this.pack, {
    required this.convertedTheme,
    required this.cleaned,
  });

  final UiPack pack;
  final bool convertedTheme;
  final bool cleaned;

  factory PackImport.parse(String input) {
    if (input.length > UiPack.maxBytes ||
        utf8.encode(input).length > UiPack.maxBytes) {
      _invalid(r'$', PackIssue.limit);
    }
    final source = _authorText(input);
    final _Object root;
    try {
      _preflight(source, legacyNumbers: true);
      root = _PackDecoder()._object(jsonDecode(source), r'$');
    } on FormatException catch (error) {
      _syntax(source, error.offset ?? source.length);
    }
    const currentKeys = {
      'schema',
      'version',
      'pages',
      'id',
      'theme',
      'navigation',
      'modes',
      'surfaces',
      'components',
    };
    final legacy =
        !root.keys.any(currentKeys.contains) &&
        root.keys.any(_Theme178.isSection);
    return PackImport._(
      UiPack.decode(legacy ? _Theme178(root).convert() : source),
      convertedTheme: legacy,
      cleaned: input.trim() != source,
    );
  }
}

/// Accept an enclosing chat fence, comments, smart quote delimiters and
/// trailing commas. Keep punctuation inside strings verbatim. Linear pass,
/// including look-back at the preceding significant token for a final comma.
String _authorText(String input) {
  var text = input.trim();
  final start = RegExp(
    r'^```(?:jsonc?)?[ \t]*\r?\n',
    caseSensitive: false,
  ).firstMatch(text);
  if (start != null && text.endsWith('```') && text.length >= start.end + 3) {
    text = text.substring(start.end, text.length - 3).trim();
  }
  final chars = text.split('');
  String? close;
  var last = -1;
  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    if (close != null) {
      if (c == r'\') {
        i++;
      } else if (c == close) {
        chars[i] = '"';
        close = null;
        last = i;
      }
      continue;
    }
    if (c == '/' && i + 1 < chars.length) {
      final next = chars[i + 1];
      if (next == '/') {
        while (i < chars.length && chars[i] != '\n' && chars[i] != '\r') {
          chars[i++] = ' ';
        }
        continue;
      }
      if (next == '*') {
        final end = text.indexOf('*/', i + 2);
        if (end < 0) _syntax(text, i);
        while (i < end + 2) {
          if (chars[i] != '\n' && chars[i] != '\r') chars[i] = ' ';
          i++;
        }
        i--;
        continue;
      }
    }
    if (c.trim().isEmpty) continue;
    if ((c == '}' || c == ']') && last >= 0 && chars[last] == ',') {
      chars[last] = ' ';
    }
    if (c == '"' || c == '“' || c == '＂' || c == '„') {
      close = c == '“' || c == '„' ? '”' : c;
      chars[i] = '"';
    }
    last = i;
  }
  return chars.join();
}

/// Import the data model from PR #178 (22a6c40), not its global theme,
/// native modules, assets or storage model. Resolve variables at import time.
class _Theme178 {
  _Theme178(this.root);

  final _Object root;
  final _reader = _PackDecoder();
  final _vars = <String, String>{};
  static const _keys = {
    'colors': {
      'primary',
      'onPrimary',
      'background',
      'surface',
      'card',
      'text',
      'mutedText',
      'border',
      'error',
    },
    'header': {'background', 'text'},
    'times': {'arriving', 'soon', 'normal', 'unknown'},
    'radius': {'card', 'time', 'input', 'button'},
    'borders': {'width'},
    'text': {'font', 'size', 'weight'},
    'home': {'layout', 'header', 'rows', 'times', 'bar'},
  };
  static bool isSection(String key) =>
      _keys.containsKey(key) || key == 'light' || key == 'dark';

  String convert() {
    _reader._only(root, r'$', {
      'name',
      'author',
      'vars',
      'light',
      'dark',
      ..._keys.keys,
    });
    if (root.containsKey('vars')) {
      final vars = _reader._object(root['vars'], 'vars');
      if (vars.length > 32) _invalid('vars', PackIssue.limit);
      for (final item in vars.entries) {
        if (item.key.length > 40 || item.value is! String) _invalid('vars');
        _vars[item.key] = item.value as String;
      }
      for (final value in _vars.values) {
        _color(value, 'vars');
      }
    }
    final shared = _sections(root, '');
    _Object forMode(String mode) {
      if (!root.containsKey(mode)) return shared;
      final overrides = _reader._object(root[mode], mode);
      _reader._only(overrides, mode, _keys.keys.toSet());
      return {...shared, ..._sections(overrides, '$mode.')};
    }

    final light = forMode('light');
    final dark = forMode('dark');
    final name = root.containsKey('name')
        ? root['name']
        : {'zh': '轉入的主題', 'en': 'Imported theme'};
    final author = root.containsKey('author') ? root['author'] : 'Local';
    // Reject malformed metadata before deriving a content id. A very large
    // JSON number may otherwise decode to infinity and fail during encoding.
    _reader._text(name, 'name', 48);
    _reader._string(author, 'author', 40);
    final list = light['home.layout'] == 'list';
    final plain = light['home.header'] == 'plain';
    final theme = <String, dynamic>{
      'light': _palette(light),
      'dark': _palette(dark),
      if (light['colors.primary'] ?? dark['colors.primary']
          case final String seed)
        'seed': seed,
      if (light['radius.card'] case final num n) 'cardRadius': n.round(),
      if (light['radius.time'] case final num n) 'timeRadius': n.round(),
      if (light['borders.width'] case final num n) 'borderWidth': n.round(),
      if (light['text.font'] case final String font) 'font': font,
      if (light['text.weight'] == 'bold') 'bold': true,
      if (light['text.size'] case final num size)
        'scale': (size * 100).round().clamp(100, 130),
      if (list) 'spacing': 'compact',
    };
    final identity = sha256
        .convert(utf8.encode(jsonEncode(root)))
        .toString()
        .substring(0, 20);
    return jsonEncode({
      'schema': UiPack.schema,
      'id': 'theme.$identity',
      'version': 1,
      'name': name,
      'author': author,
      'theme': theme,
      'pages': [
        {
          'id': 'home',
          'title': {'zh': '首頁', 'en': 'Home'},
          'blocks': [
            if (!plain)
              {
                'type': 'panel',
                'tone': 'ink',
                'blocks': [
                  {'type': 'text', 'style': 'title', 'text': name},
                  {'type': 'text', 'bind': 'clock', 'style': 'headline'},
                ],
              }
            else
              {'type': 'text', 'style': 'headline', 'text': name},
            {
              'type': 'actions',
              'layout': list ? 'pills' : 'rows',
              'items': list ? ['search', 'nearby', 'map'] : ['search'],
            },
            {
              'type': 'departures',
              'limit': 8,
              'layout': list && light['home.rows'] != 'cards'
                  ? 'lines'
                  : 'cards',
              'times': light['home.times'] ?? (list ? 'ring' : 'filled'),
            },
            {
              'type': 'actions',
              'layout': list ? 'rows' : 'grid',
              'items': list ? ['favorites'] : ['nearby', 'map', 'favorites'],
            },
          ],
        },
      ],
    });
  }

  _Object _palette(_Object entries) => {
    for (final c in PackColor.values)
      if (entries.containsKey('colors.${c.name}'))
        c.name: entries['colors.${c.name}'],
    if (entries.containsKey('header.background'))
      'header': entries['header.background'],
    if (entries.containsKey('header.text'))
      'headerText': entries['header.text'],
  };

  _Object _sections(_Object map, String prefix) {
    final flat = <String, dynamic>{};
    for (final section in _keys.entries) {
      if (!map.containsKey(section.key)) continue;
      final path = '$prefix${section.key}';
      final values = _reader._object(map[section.key], path);
      _reader._only(values, path, section.value);
      for (final entry in values.entries) {
        final key = '${section.key}.${entry.key}';
        final label = '$prefix$key';
        final value = entry.value;
        num number(num min, num max) =>
            value is num && value.isFinite && value >= min && value <= max
            ? value
            : _invalid(label);
        String option(Set<String> names) =>
            value is String && names.contains(value) ? value : _invalid(label);
        flat[key] = switch (key) {
          'home.layout' => option({'classic', 'list'}),
          'home.rows' => option({'flat', 'cards'}),
          'home.header' => option({'color', 'plain'}),
          'home.times' => option({'filled', 'ring', 'plain'}),
          'home.bar' => option({'floating', 'docked'}),
          'text.font' => option({'system', 'mono', 'serif'}),
          'text.weight' => option({'normal', 'bold'}),
          'text.size' => number(.8, 1.4),
          'borders.width' => number(0, 4),
          'header.background' => [
            for (final color in _reader._list(
              value is List ? value : [value],
              label,
              6,
            ))
              _color(color, label),
          ],
          _ when section.key == 'radius' => number(0, 40),
          _ => _color(value, label),
        };
      }
    }
    return flat;
  }

  String _color(Object? value, String path) {
    if (value is! String) _invalid(path);
    var text = value;
    for (var i = 0; text.startsWith(r'$'); i++) {
      final next = _vars[text.substring(1)];
      if (next == null || i >= 8) _invalid(path, PackIssue.reference);
      text = next;
    }
    if (text.length > 80) _invalid(path, PackIssue.limit);
    text = text.trim().toLowerCase();
    // #178 uses CSS order (alpha last). Pack surfaces are always opaque.
    if (RegExp(r'^#(?:[\da-f]{3,4}|[\da-f]{6}|[\da-f]{8})$').hasMatch(text)) {
      if (text.length >= 7) return text.substring(0, 7);
      return '#${[for (final c in text.substring(1, 4).split('')) '$c$c'].join()}';
    }
    final call = RegExp(r'^(rgb|hsl)a?\(([^()]*)\)$').firstMatch(text);
    if (call == null) _invalid(path);
    final parts = call[2]!.trim().split(RegExp(r'[\s,/]+'));
    if (parts.length < 3 || parts.length > 4) _invalid(path);
    final numbers = parts.map((part) {
      final n = double.tryParse(part.replaceFirst(RegExp(r'(%|deg)$'), ''));
      if (n == null || !n.isFinite) _invalid(path);
      return n;
    }).toList();
    double fraction(int index, double max) =>
        (numbers[index] / (parts[index].endsWith('%') ? 100 : max)).clamp(
          0.0,
          1.0,
        );
    String channel(double n) =>
        (n * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
    if (call[1] == 'rgb') {
      return '#${[for (var i = 0; i < 3; i++) channel(fraction(i, 255))].join()}';
    }
    final hue = numbers.first % 360 / 30;
    final lightness = fraction(2, 100);
    final reach = fraction(1, 100) * math.min(lightness, 1 - lightness);
    String hsl(int offset) {
      final k = (offset + hue) % 12;
      return channel(
        lightness - reach * math.max(-1, math.min(math.min(k - 3, 9 - k), 1)),
      );
    }

    return '#${hsl(0)}${hsl(8)}${hsl(4)}';
  }
}
