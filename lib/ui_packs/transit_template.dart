part of 'pack.dart';

/// One direction of an existing route, never a second route controller.
typedef PackRoute = ({
  DirectionStrip directions,
  PackRailSide map,
  int gap,
  List<TransitAction> dock,
  List<PackLayer> layers,
  TransitTemplate? header,
  TransitTemplate item,
});

typedef PackLayer = ({String key, PackText label, bool initial});

enum DirectionStrip { top, bottom, picker }

enum TransitScope { header, stop, arrival }

enum ItemTap { open, expand }

enum TransitField { route, direction, stop, number, stops }

enum TransitAction {
  open,
  expand,
  map,
  info,
  saveRoute,
  trip,
  nextDirection,
  jumpDestination,
  favorite,
  schedule,
  remind;

  static const routeTools = <TransitAction>{
    map,
    info,
    saveRoute,
    trip,
    nextDirection,
    jumpDestination,
  };
}

enum TransitTest {
  dark,
  wide,
  expanded,
  loading,
  hasVehicles,
  hasDestination,
  tripEnabled,
  paused,
  first,
  last,
  odd,
  boarding,
  destination,
  hasAlert,
}

enum PieceKind {
  row,
  column,
  wrap,
  field,
  eta,
  vehicles,
  fleet,
  button,
  rule,
  icon,
  choose,
  use;

  bool get container => this == row || this == column || this == wrap;
}

/// Also drives the visual editor. Availability depends on the use site,
/// not on the name of a shared component or its first successful expansion.
extension TemplateVocabulary on TransitScope {
  bool acceptsField(TransitField field) => switch (field) {
    TransitField.route || TransitField.direction => true,
    TransitField.stop => this != TransitScope.header,
    TransitField.number => this == TransitScope.stop,
    TransitField.stops => this != TransitScope.arrival,
  };

  bool acceptsKind(PieceKind kind) => switch (kind) {
    PieceKind.eta => this != TransitScope.header,
    PieceKind.vehicles => this == TransitScope.stop,
    PieceKind.fleet => this == TransitScope.header,
    _ => true,
  };

  bool acceptsAction(TransitAction action) => switch (action) {
    TransitAction.expand => true,
    TransitAction.open => this != TransitScope.header,
    TransitAction.favorite ||
    TransitAction.schedule ||
    TransitAction.remind => this == TransitScope.stop,
    _ =>
      this != TransitScope.arrival && TransitAction.routeTools.contains(action),
  };

  bool acceptsTest(TransitTest test) => switch (test) {
    TransitTest.dark || TransitTest.wide || TransitTest.expanded => true,
    TransitTest.loading ||
    TransitTest.hasVehicles ||
    TransitTest.hasDestination ||
    TransitTest.tripEnabled ||
    TransitTest.paused => this != TransitScope.arrival,
    _ => this == TransitScope.stop,
  };
}

enum PieceTone { plain, card, tint, ink, outline }

enum PieceAlign { start, center, end }

enum PieceText { caption, body, title, headline }

enum PieceInk { normal, muted, accent }

enum PieceLook { icon, label, filled }

enum PieceGlyph { bus, stop, clock, arrow, transfer, flag, walk, rail }

/// A host test OR a pre-resolved local display switch. A zero bit means no
/// switch. An imported string is never looked up on an application object.
final class PieceCondition {
  const PieceCondition._(this._test, this._layer, this.inverted);
  final TransitTest? _test;
  final int _layer;
  final bool inverted;

  bool matches(Set<TransitTest> tests, int layers) =>
      (_test != null ? tests.contains(_test) : layers & _layer != 0) !=
      inverted;
}

/// Fully compiled, bounded tree. No JSON map, dynamic lookup, variable name,
/// identifier of a real stop, live data or function is part of the IR.
final class TransitTemplate {
  const TransitTemplate._({
    required this.root,
    required this.scope,
    required this.tap,
    required this.actions,
    required this.tests,
    required this.layerMask,
    required this.nodeCount,
    required this.hasVehiclesSlot,
    required this.hasFleet,
  });

  static const maxComponents = 12;
  static const maxDepth = 8;
  static const maxChildren = 8;
  static const maxNodes = 36;
  static const maxButtons = 8;
  static const maxDock = 3;
  static const maxLayers = 3;

  final TransitPiece root;
  final TransitScope scope;
  final ItemTap tap;
  final Set<TransitAction> actions;
  final Set<TransitTest> tests;
  final int layerMask;
  final int nodeCount;
  final bool hasVehiclesSlot;
  final bool hasFleet;

  bool get expandable => tests.contains(TransitTest.expanded);
}

sealed class TransitPiece {
  const TransitPiece._(this.when, this.weight);
  final PieceCondition? when;
  final int? weight;
}

final class PieceGroup extends TransitPiece {
  const PieceGroup._(
    super.when,
    super.weight,
    this.kind,
    this.children,
    this.tone,
    this.align,
    this.gap,
    this.inset,
    this.radius,
    this.fold,
  ) : super._();
  final PieceKind kind;
  final List<TransitPiece> children;
  final PieceTone tone;
  final PieceAlign align;
  final int gap;
  final int inset;
  final int? radius;
  final int fold;
}

final class PieceField extends TransitPiece {
  const PieceField._(
    super.when,
    super.weight,
    this.bind,
    this.style,
    this.ink,
    this.size,
    this.bold,
    this.align,
  ) : super._();
  final TransitField bind;
  final PieceText style;
  final PieceInk ink;
  final int? size;
  final bool? bold;
  final PieceAlign? align;
}

final class PieceEta extends TransitPiece {
  const PieceEta._(super.when, super.weight, this.times, this.size) : super._();
  final DepartureTimeStyle times;
  final int size;
}

final class PieceButton extends TransitPiece {
  const PieceButton._(super.when, super.weight, this.action, this.look)
    : super._();
  final TransitAction action;
  final PieceLook look;
}

final class PieceIcon extends TransitPiece {
  const PieceIcon._(super.when, super.weight, this.name, this.ink, this.size)
    : super._();
  final PieceGlyph name;
  final PieceInk ink;
  final int size;
}

/// Native slots (`fleet`, `vehicles`) and a horizontal rule need no payload.
final class PieceSlot extends TransitPiece {
  const PieceSlot._(super.when, super.weight, this.kind) : super._();
  final PieceKind kind;
}

final class PieceUse extends TransitPiece {
  const PieceUse._(super.when, super.weight, this.id, this.body) : super._();
  // Authored name for editor provenance only. Rendering follows [body],
  // never interpreting a name as a data path or looking up an object.
  final String id;
  final TransitPiece body;
}

/// Mutually exclusive complete alternatives. Both have been checked for the
/// same required identity and ETA; only the selected branch is ever mounted.
final class PieceChoice extends TransitPiece {
  const PieceChoice._(super.when, super.weight, this.test, this.yes, this.no)
    : super._();
  final PieceCondition test;
  final TransitPiece yes;
  final TransitPiece no;
}
