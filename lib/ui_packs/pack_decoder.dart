part of 'pack.dart';

typedef _Object = Map<String, dynamic>;

Never _invalid(String path, [PackIssue issue = PackIssue.invalidValue]) =>
    throw PackFormatException(path, issue);

Never _syntax(String source, int offset) => throw PackFormatException(
  r'$',
  PackIssue.syntax,
  line:
      '\n'
          .allMatches(source.substring(0, offset.clamp(0, source.length)))
          .length +
      1,
);

/// Guard the native decoder *before* it allocates a tree. Dart's JSON map
/// decoding otherwise silently keeps the last occurrence of duplicate keys.
/// This pass only recognizes nesting, quoted keys and number tokens. The SDK
/// JSON parser is still authoritative for syntax and escape sequences.
void _preflight(String source, {bool legacyNumbers = false}) {
  if (source.length > UiPack.maxBytes ||
      utf8.encode(source).length > UiPack.maxBytes) {
    _invalid(r'$', PackIssue.limit);
  }
  final keys = <Set<String>?>[];
  var digits = 0;
  for (var i = 0; i < source.length; i++) {
    final c = source.codeUnitAt(i);
    if (c < 0x30 || c > 0x39) digits = 0;
    if (c == 0x7b || c == 0x5b) {
      if (keys.length >= 12) _invalid(r'$', PackIssue.limit);
      keys.add(c == 0x7b ? <String>{} : null);
    } else if (c == 0x7d || c == 0x5d) {
      if (keys.isEmpty) _syntax(source, i);
      keys.removeLast();
    } else if (c == 0x22) {
      final start = i++;
      while (i < source.length && source.codeUnitAt(i) != 0x22) {
        if (source.codeUnitAt(i) == 0x5c) i++;
        i++;
      }
      if (i >= source.length) _syntax(source, start);
      var next = i + 1;
      while (next < source.length && source.codeUnitAt(next) <= 0x20) {
        next++;
      }
      if (next < source.length && source.codeUnitAt(next) == 0x3a) {
        final key = jsonDecode(source.substring(start, i + 1)) as String;
        if (keys.lastOrNull?.add(key) == false) {
          _invalid(r'$', PackIssue.duplicate);
        }
      }
    } else if (!legacyNumbers && c >= 0x30 && c <= 0x39) {
      // v1 has only whole-number fields. 1.0 is an int on JS but not on VM.
      if (++digits > 6) _invalid(r'$');
      final next = i + 1 < source.length ? source.codeUnitAt(i + 1) : 0;
      if (next == 0x2e || next == 0x65 || next == 0x45) {
        _invalid(r'$');
      }
    }
  }
}

class _PackDecoder {
  static final _packId = RegExp(r'^[a-z][a-z0-9.-]{0,47}$');
  static final _localId = RegExp(r'^[a-z][a-z0-9-]{0,23}$');
  static final _seed = RegExp(r'^#[a-fA-F0-9]{6}$');
  static final _unsafeText = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069\ud800-\udfff]',
    unicode: true,
  );

  final _flags = <String, bool>{};
  final _timeChanges = <int>{};
  final _flagRefs = <String, String>{};
  final _pageLinks = <String, Map<String, String>>{};
  late String _currentPage;
  var _blockCount = 0;
  var _targetCount = 0;
  var _readsFavorites = false;
  var _departures = false;
  var _pageHasDepartures = false;

  UiPack decode(String source) {
    final _Object root;
    try {
      _preflight(source);
      root = _object(jsonDecode(source), r'$');
    } on FormatException catch (error) {
      _syntax(source, error.offset ?? source.length);
    }
    if (root['schema'] != UiPack.schema) {
      _invalid('schema', PackIssue.unsupportedSchema);
    }
    _only(root, r'$', const {
      'schema',
      'id',
      'version',
      'name',
      'author',
      'description',
      'theme',
      'modes',
      'navigation',
      'pages',
      'surfaces',
      'components',
    });
    final navigation = _choice(
      root,
      'navigation',
      '',
      PackNavigation.values,
      PackNavigation.tabs,
    );
    final modes = _list(
      root.containsKey('modes') ? root['modes'] : UiPack.defaultModes,
      'modes',
      UiPack.defaultModes.length,
    );
    if (modes.length != UiPack.defaultModes.length ||
        !modes.toSet().containsAll(UiPack.defaultModes)) {
      _invalid('modes');
    }
    final pages = <PackPage>[];
    final documents = _list(root['pages'], 'pages', UiPack.maxPages);
    for (final (index, item) in documents.indexed) {
      final path = 'pages[$index]';
      final page = _object(item, path);
      _only(page, path, const {'id', 'title', 'icon', 'blocks', 'splitAfter'});
      _currentPage = _identifier(page['id'], '$path.id');
      if (_pageLinks.containsKey(_currentPage)) {
        _invalid('$path.id', PackIssue.duplicate);
      }
      _pageLinks[_currentPage] = {};
      _pageHasDepartures = false;
      final blocks = _blocks(page['blocks'], '$path.blocks');
      pages.add((
        id: _currentPage,
        title: _text(page['title'], '$path.title', 32),
        icon: _choice(
          page,
          'icon',
          '$path.',
          PackPageIcon.values,
          PackPageIcon.page,
        ),
        blocks: blocks,
        splitAfter: page.containsKey('splitAfter')
            ? _integer(
                page['splitAfter'],
                '$path.splitAfter',
                blocks.length - 1,
              )
            : null,
      ));
    }
    _checkLinks(pages.first.id, navigation);
    final surfaces = root.containsKey('surfaces')
        ? _object(root['surfaces'], 'surfaces')
        : const <String, dynamic>{};
    _only(surfaces, 'surfaces', const {
      'search',
      'station',
      'transit',
      'arrival',
      'route',
    });
    final composition = _composition(root, surfaces);
    final compact = jsonEncode(root);
    if (utf8.encode(compact).length > UiPack.maxBytes) {
      _invalid(r'$', PackIssue.limit);
    }
    return UiPack._(
      source: compact,
      id: _identifier(root['id'], 'id', pack: true),
      version: _integer(root['version'], 'version', UiPack.maxVersion),
      name: _text(root['name'], 'name', 48),
      author: _string(root['author'], 'author', 40),
      description: root.containsKey('description')
          ? _text(root['description'], 'description', 160)
          : null,
      theme: _theme(
        root.containsKey('theme') ? root['theme'] : <String, dynamic>{},
      ),
      navigation: navigation,
      modes: List.unmodifiable(modes.cast<String>()),
      pages: List.unmodifiable(pages),
      search: surfaces.containsKey('search')
          ? _search(surfaces['search'])
          : null,
      station: surfaces.containsKey('station')
          ? _station(surfaces['station'])
          : null,
      transit: surfaces.containsKey('transit')
          ? _transit(surfaces['transit'])
          : null,
      route: composition.route,
      arrival: composition.arrival,
      initialFlags: Map.unmodifiable(_flags),
      usesFavorites: _readsFavorites || _departures,
      hasDepartures: _departures,
      timeChanges: List.unmodifiable(_timeChanges.toList()..sort()),
    );
  }

  PackTransit _transit(Object? value) {
    const path = 'surfaces.transit';
    final transit = _object(value, path);
    _only(transit, path, const {'mobile', 'rail'});
    return (
      mobile: _choice(
        transit,
        'mobile',
        '$path.',
        PackMobileNavigation.values,
        PackMobileNavigation.bar,
      ),
      rail: _choice(
        transit,
        'rail',
        '$path.',
        PackRailSide.values,
        PackRailSide.start,
      ),
    );
  }

  PackSearch _search(Object? value) {
    const path = 'surfaces.search';
    final search = _object(value, path);
    _only(search, path, const {'input', 'layout', 'badge', 'fields'});
    final all = PackResultField.values.asNameMap();
    final fields = search.containsKey('fields')
        ? _list(search['fields'], '$path.fields', all.length)
        : all.keys.toList();
    if (fields.length != all.length || !fields.toSet().containsAll(all.keys)) {
      _invalid('$path.fields');
    }
    return (
      input: _choice(
        search,
        'input',
        '$path.',
        PackInputPosition.values,
        PackInputPosition.top,
      ),
      layout: _choice(
        search,
        'layout',
        '$path.',
        PackResultLayout.values,
        PackResultLayout.cards,
      ),
      badge: _choice(
        search,
        'badge',
        '$path.',
        PackBadgePosition.values,
        PackBadgePosition.leading,
      ),
      fields: List.unmodifiable(fields.map((f) => all[f]!)),
    );
  }

  PackStation _station(Object? value) {
    const path = 'surfaces.station';
    final station = _object(value, path);
    _only(station, path, const {'sides', 'layout', 'times'});
    return (
      sides: _choice(
        station,
        'sides',
        '$path.',
        PackStationSides.values,
        PackStationSides.tabs,
      ),
      layout: _choice(
        station,
        'layout',
        '$path.',
        DepartureLayout.values,
        DepartureLayout.cards,
      ),
      times: _choice(
        station,
        'times',
        '$path.',
        DepartureTimeStyle.values,
        DepartureTimeStyle.filled,
      ),
    );
  }

  void _checkLinks(String first, PackNavigation navigation) {
    for (final entry in _flagRefs.entries) {
      if (!_flags.containsKey(entry.key)) {
        _invalid(entry.value, PackIssue.reference);
      }
    }
    for (final links in _pageLinks.values) {
      for (final entry in links.entries) {
        if (!_pageLinks.containsKey(entry.key)) {
          _invalid(entry.value, PackIssue.reference);
        }
      }
    }
    if (navigation == PackNavigation.stack) {
      final seen = <String>{};
      void visit(String id) {
        if (!seen.add(id)) return;
        _pageLinks[id]!.keys.forEach(visit);
      }

      visit(first);
      if (seen.length != _pageLinks.length) {
        _invalid('pages', PackIssue.unreachable);
      }
    }
  }

  PackTheme _theme(Object? value) {
    final theme = _object(value, 'theme');
    _only(theme, 'theme', const {
      'seed',
      'shape',
      'spacing',
      'motion',
      'font',
      'bold',
      'scale',
      'cardRadius',
      'timeRadius',
      'borderWidth',
      'light',
      'dark',
    });
    int? between(String key, int min, int max) {
      if (!theme.containsKey(key)) return null;
      final value = theme[key];
      if (value is! int || value < min || value > max) _invalid('theme.$key');
      return value;
    }

    if (theme.containsKey('bold') && theme['bold'] is! bool) {
      _invalid('theme.bold');
    }
    return (
      seed: theme.containsKey('seed')
          ? _color(theme['seed'], 'theme.seed')
          : null,
      font: _choice(theme, 'font', 'theme.', PackFont.values, PackFont.system),
      bold: (theme['bold'] as bool?) ?? false,
      scale: between('scale', 100, 130) ?? 100,
      cardRadius: between('cardRadius', 0, 40),
      timeRadius: between('timeRadius', 0, 40),
      borderWidth: between('borderWidth', 0, 4) ?? 1,
      light: theme.containsKey('light')
          ? _palette(theme['light'], 'theme.light')
          : null,
      dark: theme.containsKey('dark')
          ? _palette(theme['dark'], 'theme.dark')
          : null,
      shape: _choice(
        theme,
        'shape',
        'theme.',
        PackShape.values,
        PackShape.soft,
      ),
      spacing: _choice(
        theme,
        'spacing',
        'theme.',
        PackSpacing.values,
        PackSpacing.regular,
      ),
      motion: _choice(
        theme,
        'motion',
        'theme.',
        PackMotion.values,
        PackMotion.fade,
      ),
    );
  }

  int _color(Object? raw, String path) {
    if (raw is! String || !_seed.hasMatch(raw)) _invalid(path);
    return 0xff000000 | int.parse(raw.substring(1), radix: 16);
  }

  PackPalette _palette(Object? value, String path) {
    final object = _object(value, path);
    _only(object, path, {
      'header',
      ...PackColor.values.map((role) => role.name),
    });
    final header = object.containsKey('header')
        ? _list(object['header'], '$path.header', 6)
        : const [];
    return (
      colors: Map.unmodifiable({
        for (final role in PackColor.values)
          if (object.containsKey(role.name))
            role: _color(object[role.name], '$path.${role.name}'),
      }),
      header: List.unmodifiable([
        for (final (i, color) in header.indexed)
          _color(color, '$path.header[$i]'),
      ]),
    );
  }

  List<PackBlock> _blocks(Object? value, String path, {bool nested = false}) {
    final children = _list(value, path, UiPack.maxSiblings);
    return List.unmodifiable([
      for (final (index, child) in children.indexed)
        _block(child, '$path[$index]', nested),
    ]);
  }

  PackBlock _block(Object? value, String path, bool nested) {
    if (++_blockCount > UiPack.maxBlocks) _invalid(path, PackIssue.limit);
    final node = _object(value, path);
    final when = node.containsKey('when')
        ? _condition(node['when'], '$path.when')
        : null;
    void fields(Set<String> names) =>
        _only(node, path, {'type', 'when', ...names});

    switch (node['type']) {
      case 'text':
        fields({'text', 'bind', 'style'});
        if (node.containsKey('bind') == node.containsKey('text')) {
          _invalid('$path.text');
        }
        final style = _choice(
          node,
          'style',
          '$path.',
          PackTextStyle.values,
          PackTextStyle.body,
        );
        if (node.containsKey('text')) {
          return PackLabel._(
            when,
            style,
            _text(node['text'], '$path.text', 140),
            null,
          );
        }
        final binding = PackBinding.values
            .where((b) => b.wireName == node['bind'])
            .firstOrNull;
        if (binding == null) _invalid('$path.bind');
        if (binding == PackBinding.favorites) _readsFavorites = true;
        return PackLabel._(when, style, null, binding);
      case 'panel':
        fields({'tone', 'blocks'});
        if (nested) _invalid(path, PackIssue.limit);
        return PackPanel._(
          when,
          _choice(node, 'tone', '$path.', PackTone.values, PackTone.card),
          _blocks(node['blocks'], '$path.blocks', nested: true),
        );
      case 'actions':
        fields({'layout', 'items'});
        final items = _list(node['items'], '$path.items', 8);
        _targetCount += items.length;
        if (_targetCount > UiPack.maxTargets) {
          _invalid('$path.items', PackIssue.limit);
        }
        final targets = <PackTarget>{};
        for (final (index, item) in items.indexed) {
          final itemPath = '$path.items[$index]';
          if (!targets.add(_target(item, itemPath))) {
            _invalid(itemPath, PackIssue.duplicate);
          }
        }
        return PackActions._(
          when,
          _choice(node, 'layout', '$path.', PackLayout.values, PackLayout.rows),
          List.unmodifiable(targets),
        );
      case 'toggle':
        fields({'label', 'key', 'initial'});
        final key = _identifier(node['key'], '$path.key');
        if (_flags.containsKey(key)) _invalid('$path.key', PackIssue.duplicate);
        final initial = node.containsKey('initial') ? node['initial'] : false;
        if (initial is! bool) _invalid('$path.initial');
        _flags[key] = initial;
        return PackToggle._(when, key, _text(node['label'], '$path.label', 64));
      case 'departures':
        fields({'limit', 'layout', 'times'});
        if (nested || _pageHasDepartures) _invalid(path, PackIssue.limit);
        _pageHasDepartures = _departures = true;
        return PackDepartures._(
          when,
          _choice(
            node,
            'layout',
            '$path.',
            DepartureLayout.values,
            DepartureLayout.cards,
          ),
          node.containsKey('limit')
              ? _integer(node['limit'], '$path.limit', 8)
              : 4,
          _choice(
            node,
            'times',
            '$path.',
            DepartureTimeStyle.values,
            DepartureTimeStyle.filled,
          ),
        );
      case 'divider':
        fields({});
        return PackDivider._(when);
      default:
        _invalid('$path.type');
    }
  }

  PackCondition _condition(Object? raw, String path) {
    if (raw is! String) _invalid(path);
    final inverted = raw.startsWith('!');
    final name = inverted ? raw.substring(1) : raw;
    if (name.startsWith('flag.')) {
      final flag = _identifier(name.substring(5), path);
      _flagRefs[flag] = path;
      return (
        test: PackTest.flag,
        flag: flag,
        window: null,
        inverted: inverted,
      );
    }
    if (name.startsWith('time:')) {
      final window = PackTimeWindow.tryParse(name);
      if (window == null) _invalid(path);
      _timeChanges.addAll([window.start, window.end]);
      if (_timeChanges.length > UiPack.maxTimeChanges) {
        _invalid(path, PackIssue.limit);
      }
      return (
        test: PackTest.time,
        flag: null,
        window: window,
        inverted: inverted,
      );
    }
    final test = PackTest.values.asNameMap()[name];
    if (test == null || test == PackTest.flag || test == PackTest.time) {
      _invalid(path);
    }
    if (test == PackTest.hasFavorites) _readsFavorites = true;
    return (test: test, flag: null, window: null, inverted: inverted);
  }

  PackTarget _target(Object? item, String path) {
    if (item is! String) _invalid(path);
    if (item.startsWith('page:')) {
      final page = _identifier(item.substring(5), path);
      _pageLinks[_currentPage]![page] = path;
      return (action: PackAction.page, page: page);
    }
    final action = PackAction.values.asNameMap()[item];
    if (action == null || action == PackAction.page) _invalid(path);
    return (action: action, page: null);
  }

  _Object _object(Object? value, String path) =>
      value is _Object ? value : _invalid(path);

  void _only(_Object value, String path, Set<String> allowed) {
    for (final key in value.keys) {
      if (allowed.contains(key)) continue;
      throw PackFormatException(
        path,
        PackIssue.unknownField,
        hint: _closestKey(key, allowed),
      );
    }
  }

  // Only suggest known names. Keep edit distance work bounded even when the
  // entire 16 KiB allowance is spent on one unrecognized key.
  String? _closestKey(String key, Set<String> allowed) {
    if (key.length > 32) return null;
    final wanted = key.toLowerCase();
    var best = key.length > 4 ? 3 : 2;
    String? hint;
    for (final name in allowed) {
      if ((name.length - key.length).abs() >= best) continue;
      final lower = name.toLowerCase();
      final row = List.generate(name.length + 1, (index) => index);
      for (var i = 0; i < wanted.length; i++) {
        var diagonal = row[0];
        row[0] = i + 1;
        for (var j = 1; j <= name.length; j++) {
          final old = row[j];
          row[j] = math.min(
            math.min(old, row[j - 1]) + 1,
            diagonal + (wanted[i] == lower[j - 1] ? 0 : 1),
          );
          diagonal = old;
        }
      }
      if (row.last < best) {
        best = row.last;
        hint = name;
      }
    }
    return hint;
  }

  List<dynamic> _list(Object? value, String path, int max) {
    if (value is! List || value.isEmpty) _invalid(path);
    if (value.length > max) _invalid(path, PackIssue.limit);
    return value;
  }

  int _integer(Object? value, String path, int max) =>
      value is int && value >= 1 && value <= max ? value : _invalid(path);

  String _identifier(Object? value, String path, {bool pack = false}) =>
      value is String && (pack ? _packId : _localId).hasMatch(value)
      ? value
      : _invalid(path);

  String _string(Object? value, String path, int max) {
    if (value is! String ||
        value.trim().isEmpty ||
        _unsafeText.hasMatch(value)) {
      _invalid(path);
    }
    if (value.length > max) _invalid(path, PackIssue.limit);
    return value.trim();
  }

  PackText _text(Object? value, String path, int max) {
    if (value is String) {
      final text = _string(value, path, max);
      return (zh: text, en: text);
    }
    final text = _object(value, path);
    _only(text, path, const {'zh', 'en'});
    return (
      zh: _string(text['zh'], '$path.zh', max),
      en: _string(text['en'], '$path.en', max),
    );
  }

  T _choice<T extends Enum>(
    _Object object,
    String key,
    String prefix,
    List<T> choices,
    T fallback,
  ) {
    if (!object.containsKey(key)) return fallback;
    return choices.asNameMap()[object[key]] ?? _invalid('$prefix$key');
  }
}
