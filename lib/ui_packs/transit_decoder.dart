part of 'pack.dart';

typedef _Fragment = ({String path, _Object body});
typedef _Composition = ({PackRoute? route, TransitTemplate? arrival});

extension _CompositionDecoder on _PackDecoder {
  _Composition _composition(_Object root, _Object surfaces) {
    if (!root.containsKey('components') &&
        !surfaces.containsKey('arrival') &&
        !surfaces.containsKey('route')) {
      return (route: null, arrival: null);
    }
    final fragments = <String, _Fragment>{};
    final used = <String>{};
    if (root.containsKey('components')) {
      final entries = _list(
        root['components'],
        'components',
        TransitTemplate.maxComponents,
      );
      for (final (i, entry) in entries.indexed) {
        final path = 'components[$i]';
        final part = _object(entry, path);
        _only(part, path, const {'id', 'body'});
        final id = _identifier(part['id'], '$path.id');
        if (fragments.containsKey(id)) {
          _invalid('$path.id', PackIssue.duplicate);
        }
        fragments[id] = (
          path: '$path.body',
          body: _object(part['body'], '$path.body'),
        );
      }
    }

    final switches = <String, int>{};
    TransitTemplate tree(_Object parent, String path, TransitScope scope) {
      final header = scope == TransitScope.header;
      final name = header ? 'header' : 'item';
      final tap = header
          ? ItemTap.open
          : _choice(parent, 'tap', '$path.', ItemTap.values, ItemTap.open);
      return _TemplateCompiler(
        this,
        fragments,
        used,
        scope,
        scope == TransitScope.arrival ? const {} : switches,
      ).compile(parent[name], '$path.$name', tap);
    }

    PackRoute? route;
    if (surfaces.containsKey('route')) {
      const path = 'surfaces.route';
      final input = _object(surfaces['route'], path);
      _only(input, path, const {
        'item',
        'header',
        'directions',
        'map',
        'gap',
        'tap',
        'dock',
        'layers',
      });
      final layers = <PackLayer>[];
      if (input.containsKey('layers')) {
        final list = _list(
          input['layers'],
          '$path.layers',
          TransitTemplate.maxLayers,
        );
        for (final (i, raw) in list.indexed) {
          final at = '$path.layers[$i]';
          final layer = _object(raw, at);
          _only(layer, at, const {'key', 'label', 'initial'});
          final key = _identifier(layer['key'], '$at.key');
          final label = _text(layer['label'], '$at.label', 24);
          final initial = layer.containsKey('initial')
              ? layer['initial']
              : false;
          if (initial is! bool) _invalid('$at.initial');
          if (switches.containsKey(key)) {
            _invalid('$at.key', PackIssue.duplicate);
          }
          if (layers.any(
            (l) => l.label.zh == label.zh || l.label.en == label.en,
          )) {
            _invalid('$at.label', PackIssue.duplicate);
          }
          switches[key] = 1 << i;
          layers.add((key: key, label: label, initial: initial));
        }
      }
      final dock = <TransitAction>{};
      if (input.containsKey('dock')) {
        final tools = _list(
          input['dock'],
          '$path.dock',
          TransitTemplate.maxDock,
        );
        for (final (i, raw) in tools.indexed) {
          final tool = TransitAction.values.asNameMap()[raw];
          if (tool == null || !TransitAction.routeTools.contains(tool)) {
            _invalid('$path.dock[$i]');
          }
          if (!dock.add(tool)) _invalid('$path.dock[$i]', PackIssue.duplicate);
        }
      }
      route = (
        directions: _choice(
          input,
          'directions',
          '$path.',
          DirectionStrip.values,
          DirectionStrip.top,
        ),
        map: _choice(
          input,
          'map',
          '$path.',
          PackRailSide.values,
          PackRailSide.end,
        ),
        gap: _range(input, 'gap', path, 0, 20, 8),
        dock: List.unmodifiable(dock),
        layers: List.unmodifiable(layers),
        header: input.containsKey('header')
            ? tree(input, path, TransitScope.header)
            : null,
        item: tree(input, path, TransitScope.stop),
      );
      final usedLayers = route.item.layerMask | (route.header?.layerMask ?? 0);
      for (var i = 0; i < layers.length; i++) {
        if (usedLayers & (1 << i) == 0) {
          _invalid('$path.layers[$i]', PackIssue.unreachable);
        }
      }
    }
    TransitTemplate? arrival;
    if (surfaces.containsKey('arrival')) {
      const path = 'surfaces.arrival';
      if (!_departures && !surfaces.containsKey('station')) {
        _invalid(path, PackIssue.unreachable);
      }
      final input = _object(surfaces['arrival'], path);
      _only(input, path, const {'item', 'tap'});
      arrival = tree(input, path, TransitScope.arrival);
    }
    for (final part in fragments.entries) {
      if (!used.contains(part.key)) {
        _invalid(part.value.path, PackIssue.unreachable);
      }
    }
    return (route: route, arrival: arrival);
  }

  int _range(
    _Object obj,
    String name,
    String path,
    int min,
    int max,
    int fallback,
  ) {
    if (!obj.containsKey(name)) return fallback;
    final value = obj[name];
    return value is int && value >= min && value <= max
        ? value
        : _invalid('$path.$name');
  }
}

/// Facts guaranteed by **all** paths reaching the current node. A choice
/// forks just these sets, never the resource counters or capability reports.
class _Guarantees {
  final buttons = <TransitAction>{};
  final fields = <TransitField>{};
  final slots = <PieceKind>{};

  _Guarantees fork() => _Guarantees()
    ..buttons.addAll(buttons)
    ..fields.addAll(fields)
    ..slots.addAll(slots);

  void join(_Guarantees other, String path) {
    if (fields.length != other.fields.length ||
        !fields.containsAll(other.fields)) {
      _invalid('$path.bind', PackIssue.unreachable);
    }
    for (final slot in const [PieceKind.eta, PieceKind.vehicles]) {
      if (slots.contains(slot) != other.slots.contains(slot)) {
        _invalid('$path.${slot.name}', PackIssue.unreachable);
      }
    }
    // Optional fleet is still subject to at most one per visible header.
    slots.addAll(other.slots);
    buttons.retainAll(other.buttons);
  }
}

/// Validate references in their *actual* scope, including the ancestors'
/// visibility. Budget before following a reference: a tiny DAG can otherwise
/// expand exponentially, even when every edge is acyclic.
final class _TemplateCompiler {
  _TemplateCompiler(
    this._reader,
    this._parts,
    this._used,
    this._scope,
    this._layers,
  );
  final _PackDecoder _reader;
  final Map<String, _Fragment> _parts;
  final Set<String> _used;
  final TransitScope _scope;
  final Map<String, int> _layers;
  int _layerMask = 0;
  final _stack = <String>{};
  final _actions = <TransitAction>{};
  final _tests = <TransitTest>{};
  var _guarantees = _Guarantees();
  Set<TransitAction> get _always => _guarantees.buttons;
  Set<TransitField> get _requiredFields => _guarantees.fields;
  Set<PieceKind> get _singletons => _guarantees.slots;
  int _nodes = 0;
  int _buttons = 0;

  TransitTemplate compile(Object? raw, String path, ItemTap tap) {
    final root = _piece(raw, path, 1, false);
    if (_scope != TransitScope.header) {
      if (!_singletons.contains(PieceKind.eta)) _invalid('$path.eta');
      for (final field in [
        TransitField.stop,
        if (_scope == TransitScope.arrival) ...[
          TransitField.route,
          TransitField.direction,
        ],
      ]) {
        if (!_requiredFields.contains(field)) _invalid('$path.${field.name}');
      }
      if (tap == ItemTap.expand && !_always.contains(TransitAction.open)) {
        _invalid('$path.open', PackIssue.unreachable);
      }
    }
    final expands =
        tap == ItemTap.expand || _actions.contains(TransitAction.expand);
    if (expands != _tests.contains(TransitTest.expanded) ||
        (expands &&
            tap != ItemTap.expand &&
            !_always.contains(TransitAction.expand))) {
      _invalid('$path.expand', PackIssue.unreachable);
    }
    return TransitTemplate._(
      scope: _scope,
      root: root,
      tap: tap,
      actions: Set.unmodifiable(_actions),
      tests: Set.unmodifiable(_tests),
      layerMask: _layerMask,
      hasVehiclesSlot: _singletons.contains(PieceKind.vehicles),
      hasFleet: _singletons.contains(PieceKind.fleet),
      nodeCount: _nodes,
    );
  }

  PieceCondition _condition(Object? raw, String path) {
    if (raw is! String) _invalid(path);
    final inverted = raw.startsWith('!');
    final name = inverted ? raw.substring(1) : raw;
    if (name.startsWith('layer.')) {
      final bit = _layers[_reader._identifier(name.substring(6), path)];
      if (bit == null) _invalid(path, PackIssue.reference);
      _layerMask |= bit;
      return PieceCondition._(null, bit, inverted);
    }
    final test = TransitTest.values.asNameMap()[name];
    if (test == null || !_scope.acceptsTest(test)) _invalid(path);
    _tests.add(test);
    return PieceCondition._(test, 0, inverted);
  }

  TransitPiece _piece(Object? raw, String path, int depth, bool conditional) {
    if (++_nodes > TransitTemplate.maxNodes ||
        depth > TransitTemplate.maxDepth) {
      _invalid(path, PackIssue.limit);
    }
    final obj = _reader._object(raw, path);
    final kind = PieceKind.values.asNameMap()[obj['type']];
    if (kind == null || !_scope.acceptsKind(kind)) _invalid('$path.type');
    void allow(Set<String> keys) =>
        _reader._only(obj, path, {'type', 'weight', 'when', ...keys});
    int range(String key, int min, int max, int fallback) =>
        _reader._range(obj, key, path, min, max, fallback);
    T choice<T extends Enum>(String key, List<T> values, T fallback) =>
        _reader._choice(obj, key, '$path.', values, fallback);

    final when = obj.containsKey('when')
        ? _condition(obj['when'], '$path.when')
        : null;
    final weight = obj.containsKey('weight') ? range('weight', 1, 6, 1) : null;
    final gated = conditional || when != null;
    switch (kind) {
      case PieceKind.choose:
        allow({'test', 'children'});
        final test = _condition(obj['test'], '$path.test');
        final children = _reader._list(obj['children'], '$path.children', 2);
        if (children.length != 2) _invalid('$path.children');
        final before = _guarantees;
        _guarantees = before.fork();
        final yes = _piece(
          children.first,
          '$path.children[0]',
          depth + 1,
          gated,
        );
        final yesFacts = _guarantees;
        _guarantees = before;
        final no = _piece(children.last, '$path.children[1]', depth + 1, gated);
        _guarantees.join(yesFacts, path);
        return PieceChoice._(when, weight, test, yes, no);
      case PieceKind.use:
        allow({'id'});
        final id = _reader._identifier(obj['id'], '$path.id');
        final part = _parts[id];
        if (part == null || !_stack.add(id)) {
          _invalid('$path.id', PackIssue.reference);
        }
        _used.add(id);
        final child = _piece(part.body, part.path, depth + 1, gated);
        _stack.remove(id);
        return PieceUse._(when, weight, id, child);
      case PieceKind.row:
      case PieceKind.column:
      case PieceKind.wrap:
        allow({
          'children',
          'gap',
          'inset',
          'tone',
          'align',
          'radius',
          if (kind == PieceKind.row) 'fold',
        });
        final children = _reader._list(
          obj['children'],
          '$path.children',
          TransitTemplate.maxChildren,
        );
        return PieceGroup._(
          when,
          weight,
          kind,
          List.unmodifiable([
            for (final (i, item) in children.indexed)
              _piece(item, '$path.children[$i]', depth + 1, gated),
          ]),
          choice('tone', PieceTone.values, PieceTone.plain),
          choice('align', PieceAlign.values, PieceAlign.start),
          range('gap', 0, 20, 6),
          range('inset', 0, 20, 0),
          obj.containsKey('radius') ? range('radius', 0, 32, 0) : null,
          range('fold', 0, 900, 0),
        );
      case PieceKind.field:
        allow({'bind', 'style', 'ink', 'size', 'bold', 'align'});
        if (obj.containsKey('bold') && obj['bold'] is! bool) {
          _invalid('$path.bold');
        }
        final field = TransitField.values.asNameMap()[obj['bind']];
        if (field == null || !_scope.acceptsField(field)) {
          _invalid('$path.bind');
        }
        if (field == TransitField.stop ||
            (_scope == TransitScope.arrival &&
                (field == TransitField.route ||
                    field == TransitField.direction))) {
          if (gated) _invalid('$path.bind', PackIssue.unreachable);
          if (!_requiredFields.add(field)) {
            _invalid('$path.bind', PackIssue.duplicate);
          }
        }
        return PieceField._(
          when,
          weight,
          field,
          choice('style', PieceText.values, PieceText.body),
          choice('ink', PieceInk.values, PieceInk.normal),
          obj.containsKey('size') ? range('size', 12, 34, 16) : null,
          obj['bold'] as bool?,
          obj.containsKey('align')
              ? choice('align', PieceAlign.values, PieceAlign.start)
              : null,
        );
      case PieceKind.button:
        allow({'action', 'look'});
        if (++_buttons > TransitTemplate.maxButtons) {
          _invalid(path, PackIssue.limit);
        }
        final action = TransitAction.values.asNameMap()[obj['action']];
        if (action == null || !_scope.acceptsAction(action)) {
          _invalid('$path.action');
        }
        _actions.add(action);
        if (!gated) _always.add(action);
        return PieceButton._(
          when,
          weight,
          action,
          choice('look', PieceLook.values, PieceLook.icon),
        );
      case PieceKind.icon:
        allow({'name', 'ink', 'size'});
        final name = PieceGlyph.values.asNameMap()[obj['name']];
        if (name == null) _invalid('$path.name');
        return PieceIcon._(
          when,
          weight,
          name,
          choice('ink', PieceInk.values, PieceInk.normal),
          range('size', 16, 40, 22),
        );
      case PieceKind.eta:
      case PieceKind.vehicles:
      case PieceKind.fleet:
        if (kind != PieceKind.fleet && gated) {
          _invalid(path, PackIssue.unreachable);
        }
        if (!_singletons.add(kind)) _invalid(path, PackIssue.duplicate);
        if (kind == PieceKind.eta) {
          allow({'size', 'times'});
          return PieceEta._(
            when,
            weight,
            choice(
              'times',
              DepartureTimeStyle.values,
              DepartureTimeStyle.filled,
            ),
            range('size', 48, 76, 58),
          );
        }
        allow({});
        return PieceSlot._(when, weight, kind);
      case PieceKind.rule:
        allow({});
        return PieceSlot._(when, weight, kind);
    }
  }
}
