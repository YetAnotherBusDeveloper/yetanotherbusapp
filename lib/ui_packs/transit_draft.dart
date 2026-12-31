import 'dart:convert';

import 'pack.dart';

typedef PieceJson = Map<String, dynamic>;

/// An address in the authored document, never a pointer into rider data.
/// The same copy of a component may have several places on the live canvas.
typedef PieceAddress = ({String? component, List<int> trail});

/// The scopes that an edit will affect. Count actual uses, including both
/// sides of a choice and indirect uses. The IR has already been bounded;
/// never traverse an unvalidated JSON graph to build the editor's menus.
class PieceHosts {
  PieceHosts._(this.counts, this._ancestors, this.roots);
  final Map<TransitScope, int> counts;
  final Set<String> _ancestors;
  final Set<TransitPiece> roots;

  factory PieceHosts._for(UiPack base, TransitScope scope, String? component) {
    if (component == null) return PieceHosts._({scope: 1}, const {}, const {});
    final ancestors = {component};
    final roots = <TransitPiece>{};

    // Choices and references do not paint themselves. Outline the resolved
    // root, but never force the other branch into the preview.
    void mark(TransitPiece piece) {
      switch (piece) {
        case PieceUse():
          mark(piece.body);
        case PieceChoice():
          mark(piece.yes);
          mark(piece.no);
        default:
          roots.add(piece);
      }
    }

    int count(TransitPiece piece) {
      if (piece is PieceUse) {
        if (piece.id == component) {
          mark(piece.body);
          return 1;
        }
        final n = count(piece.body);
        if (n != 0) ancestors.add(piece.id);
        return n;
      }
      return switch (piece) {
        PieceChoice() => count(piece.yes) + count(piece.no),
        PieceGroup() => piece.children.fold<int>(
          0,
          (sum, child) => sum + count(child),
        ),
        _ => 0,
      };
    }

    final result = <TransitScope, int>{};
    for (final template in [
      base.route?.item,
      base.route?.header,
      base.arrival,
    ]) {
      if (template == null) continue;
      final n = count(template.root);
      if (n != 0) result[template.scope] = n;
    }
    return PieceHosts._(
      Map.unmodifiable(result),
      Set.unmodifiable(ancestors),
      Set.unmodifiable(roots),
    );
  }

  bool get includesArrival => counts.containsKey(TransitScope.arrival);
  bool acceptsField(TransitField field) =>
      counts.keys.every((s) => s.acceptsField(field));
  bool acceptsAction(TransitAction action) =>
      counts.keys.every((s) => s.acceptsAction(action));
  bool acceptsTest(TransitTest test) =>
      counts.keys.every((s) => s.acceptsTest(test));
  bool acceptsKind(PieceKind kind) =>
      counts.keys.every((s) => s.acceptsKind(kind));
}

/// A short-lived transaction on a detached copy. The editor commits [finish]
/// or keeps the *entire* previous pack including its history and relationships.
/// These operations are UI conveniences, not a second validating compiler.
class TransitDraft {
  TransitDraft(this.base, this.scope, {this.component}) : doc = base.draft();
  final UiPack base;
  final TransitScope scope;
  final String? component;
  final PieceJson doc;
  late final hosts = PieceHosts._for(base, scope, component);

  static PieceJson field(TransitField name) => {
    'type': 'field',
    'bind': name.name,
  };
  static PieceJson button(TransitAction action) => {
    'type': 'button',
    'action': action.name,
  };
  static PieceJson group(PieceKind type, List<dynamic> children) => {
    'type': type.name,
    'children': children,
  };
  static PieceJson use(String id) => {'type': 'use', 'id': id};
  static PieceJson clone(PieceJson value) =>
      jsonDecode(jsonEncode(value)) as PieceJson;

  PieceJson get surfaces => doc['surfaces'] as PieceJson? ?? const {};
  String get _surface => scope == TransitScope.arrival ? 'arrival' : 'route';
  String get _slot => scope == TransitScope.header ? 'header' : 'item';
  PieceJson get settings => surfaces[_surface] as PieceJson? ?? const {};
  List<dynamic> get _parts => doc['components'] as List? ?? const [];
  List<String> get names => [for (final part in _parts) part['id'] as String];
  List<String> get linkable =>
      names.where((name) => !hosts._ancestors.contains(name)).toList();
  PieceJson _part(String name) =>
      _parts.firstWhere((part) => part['id'] == name) as PieceJson;
  PieceJson? get root => component == null
      ? settings[_slot] as PieceJson?
      : _part(component!)['body'] as PieceJson;

  TransitTemplate? get template => switch (scope) {
    TransitScope.header => base.route?.header,
    TransitScope.stop => base.route?.item,
    TransitScope.arrival => base.arrival,
  };

  /// For an editor tap on the actual preview, trace the typed child back
  /// through a use site, rather than guessing from its displayed text.
  PieceAddress? addressOf(TransitPiece wanted) {
    PieceAddress? visit(TransitPiece piece, PieceAddress at) {
      if (identical(piece, wanted)) return at;
      if (piece is PieceUse) {
        return visit(piece.body, (component: piece.id, trail: const []));
      }
      final nested = switch (piece) {
        PieceGroup() => piece.children,
        PieceChoice() => [piece.yes, piece.no],
        _ => null,
      };
      if (nested != null) {
        for (final (i, child) in nested.indexed) {
          final result = visit(child, (
            component: at.component,
            trail: [...at.trail, i],
          ));
          if (result != null) return result;
        }
      }
      return null;
    }

    if (template == null) return null;
    return visit(template!.root, (component: null, trail: const []));
  }

  String get nextId {
    final used = names.toSet();
    int index = 1;
    while (used.contains('part-$index')) {
      index++;
    }
    return 'part-$index';
  }

  void enable() {
    final all = doc['surfaces'] ??= <String, dynamic>{};
    if (scope == TransitScope.arrival) {
      // Explicitly described by the start button when there is no source.
      if (!base.hasDepartures) all['station'] ??= <String, dynamic>{};
      all['arrival'] ??= <String, dynamic>{
        'item': group(PieceKind.row, [
          {'type': 'eta'},
          group(PieceKind.column, [
            {...field(TransitField.route), 'style': 'title'},
            field(TransitField.stop),
            {...field(TransitField.direction), 'style': 'caption'},
          ]),
        ]),
      };
    } else {
      all['route'] ??= <String, dynamic>{
        'item': group(PieceKind.row, [
          {'type': 'eta'},
          {...field(TransitField.stop), 'style': 'title'},
        ]),
      };
      if (scope == TransitScope.header) {
        all['route']['header'] ??= group(PieceKind.column, [
          {...field(TransitField.route), 'style': 'headline'},
          field(TransitField.direction),
        ]);
      }
    }
  }

  void disable() {
    if (scope == TransitScope.header) {
      settings.remove('header');
    } else {
      surfaces.remove(_surface);
    }
    if (surfaces.isEmpty) doc.remove('surfaces');
  }

  PieceJson at(List<int> path) {
    var value = root!;
    for (final index in path) {
      value = value['children'][index] as PieceJson;
    }
    return value;
  }

  Iterable<List<int>> get paths sync* {
    Iterable<List<int>> walk(PieceJson node, List<int> trail) sync* {
      yield trail;
      if (node['children'] case final List children) {
        for (final (i, child) in children.indexed) {
          yield* walk(child as PieceJson, [...trail, i]);
        }
      }
    }

    final tree = root;
    if (tree != null) yield* walk(tree, const []);
  }

  void replace(List<int> path, PieceJson next) {
    if (path.isEmpty) {
      if (component == null) {
        settings[_slot] = next;
      } else {
        _part(component!)['body'] = next;
      }
    } else {
      _siblings(path)[path.last] = next;
    }
  }

  List _siblings(List<int> path) =>
      at(path.sublist(0, path.length - 1))['children'] as List;
  void add(List<int> path, PieceJson child) =>
      (at(path)['children'] as List).add(child);
  void wrap(List<int> path, PieceKind kind) =>
      replace(path, group(kind, [at(path)]));

  void branch(List<int> path, String test) {
    final source = at(path);
    replace(path, {
      'type': 'choose',
      'test': test,
      'children': <dynamic>[source, clone(source)],
    });
  }

  void branchWithLayer(List<int> path, String label) {
    final layers = settings['layers'] ??= <dynamic>[];
    final used = {for (final item in layers) item['key']};
    var index = 1;
    while (used.contains('view-$index')) {
      index++;
    }
    final key = 'view-$index';
    layers.add(<String, dynamic>{'key': key, 'label': label, 'initial': true});
    branch(path, 'layer.$key');
  }

  void keepBranch(List<int> path, int index) {
    final choice = at(path);
    final child = choice['children'][index] as PieceJson;
    replace(path, _applyWrapper(choice, child));
  }

  void duplicate(List<int> path) =>
      _siblings(path).insert(path.last + 1, clone(at(path)));
  void swap(List<int> path, int offset) {
    final list = _siblings(path);
    final index = path.last + offset;
    if (index < 0 || index >= list.length) return;
    list.insert(index, list.removeAt(path.last));
  }

  void remove(List<int> path) {
    final siblings = _siblings(path);
    siblings.removeAt(path.last);
    if (siblings.isEmpty && path.length > 1) {
      remove(path.sublist(0, path.length - 1));
    }
  }

  static bool canMove(List<int> source, List<int> target) {
    if (source.isEmpty) return false;
    if (target.length < source.length) return true;
    for (var i = 0; i < source.length; i++) {
      if (source[i] != target[i]) return true;
    }
    return false;
  }

  void move(List<int> source, List<int> target) {
    if (!canMove(source, target)) return;
    // Add first: removing the last child can also prune its old container.
    add(target, at(source));
    remove(source);
  }

  void extract(List<int> path, String id) {
    final parts = doc['components'] ??= <dynamic>[];
    parts.add(<String, dynamic>{'id': id, 'body': at(path)});
    replace(path, use(id));
  }

  /// Swap in one step, e.g. replace the required ETA with a shared ETA.
  /// "Delete, then insert" and "insert, then delete" are both invalid.
  void link(List<int> path, String id) {
    final previous = at(path);
    replace(path, {
      ...use(id),
      'weight': ?previous['weight'],
      'when': ?previous['when'],
    });
  }

  void detach(List<int> path) {
    final ref = at(path);
    final body = clone(_part(ref['id'] as String)['body'] as PieceJson);
    replace(path, _applyWrapper(ref, body));
  }

  PieceJson _applyWrapper(PieceJson ref, PieceJson body) {
    if (ref.containsKey('when') && body.containsKey('when')) {
      body = {
        ...group(PieceKind.column, [body]),
        'weight': ?body['weight'],
      };
    }
    for (final key in ['weight', 'when']) {
      if (ref.containsKey(key)) body[key] = ref[key];
    }
    return body;
  }

  /// One deliberate gesture creates an accessible interaction, not an
  /// invalid period where a hidden action has no way to reveal it.
  void setTap(ItemTap tap) {
    final before = template!;
    if (tap == before.tap ||
        scope == TransitScope.header ||
        component != null) {
      return;
    }
    settings['tap'] = tap.name;
    bool guaranteed(TransitPiece piece, TransitAction action) {
      if (piece.when != null) return false;
      return switch (piece) {
        PieceButton() => piece.action == action,
        PieceUse() => guaranteed(piece.body, action),
        PieceChoice() =>
          guaranteed(piece.yes, action) && guaranteed(piece.no, action),
        PieceGroup() => piece.children.any(
          (child) => guaranteed(child, action),
        ),
        _ => false,
      };
    }

    PieceJson next = root!;
    final primary = tap == ItemTap.expand
        ? TransitAction.open
        : TransitAction.expand;
    if (!guaranteed(before.root, primary)) {
      // Prefer the existing line over another wrapper. In particular the
      // author's first arrival tree already contains a nested column.
      if (next['type'] == 'row' &&
          (next['children'] as List).length < TransitTemplate.maxChildren) {
        (next['children'] as List).add(button(primary));
      } else if (next['type'] == 'column' &&
          (next['children'] as List).length < TransitTemplate.maxChildren) {
        (next['children'] as List).insert(1, button(primary));
      } else {
        next = {
          ...group(PieceKind.row, [next, button(primary)]),
          'align': 'center',
        };
      }
    }
    if (tap == ItemTap.expand && !before.expandable) {
      next = group(PieceKind.column, [
        next,
        {
          ...group(PieceKind.wrap, [
            if (scope == TransitScope.stop) ...[
              {...button(TransitAction.favorite), 'look': 'label'},
              {
                ...button(TransitAction.remind),
                'look': 'label',
                'when': 'tripEnabled',
              },
              {...button(TransitAction.schedule), 'look': 'label'},
            ] else
              {...button(TransitAction.open), 'look': 'filled'},
          ]),
          'when': 'expanded',
        },
      ]);
    }
    replace(const [], next);
  }

  // A removed use must not leave a hidden fragment (or its dependencies) in
  // a shared file. Retain definitions that are still used by another surface.
  void _prune() {
    final layers = surfaces['route']?['layers'] as List?;
    if (_parts.isEmpty && layers == null) return;
    final byName = <String, PieceJson>{
      for (final part in _parts)
        part['id'] as String: part['body'] as PieceJson,
    };
    final used = <String>{};
    final usedLayers = <String>{};
    void visit(PieceJson? node) {
      if (node == null) return;
      for (final field in ['when', 'test']) {
        final name = (node[field] as String?)?.replaceFirst('!', '');
        if (name != null && name.startsWith('layer.')) {
          usedLayers.add(name.substring(6));
        }
      }
      if (node['type'] == 'use') {
        final id = node['id'] as String;
        if (used.add(id)) visit(byName[id]);
      }
      if (node['children'] case final List children) {
        for (final child in children) {
          visit(child as PieceJson);
        }
      }
    }

    visit(surfaces['route']?['header']);
    visit(surfaces['route']?['item']);
    visit(surfaces['arrival']?['item']);
    if (_parts.isNotEmpty) {
      _parts.removeWhere((part) => !used.contains(part['id']));
      if (_parts.isEmpty) doc.remove('components');
    }
    if (layers != null) {
      layers.removeWhere((layer) => !usedLayers.contains(layer['key']));
      if (layers.isEmpty) surfaces['route'].remove('layers');
    }
  }

  UiPack finish() {
    _prune();
    return UiPack.decode(jsonEncode(doc));
  }
}
