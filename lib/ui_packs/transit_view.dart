import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../core/readability.dart';
import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_health.dart';
import 'pack_theme.dart';
import 'route_layers.dart';
import 'transit_actions.dart';

/// Installed only around a synthetic editor sample. A pick points to an IR
/// node; no real transit value, sample text or gesture becomes authored data.
class TransitInspector extends InheritedWidget {
  const TransitInspector({
    required this.pick,
    required super.child,
    this.highlights = const {},
    super.key,
  });
  final ValueChanged<TransitPiece>? pick;
  final Set<TransitPiece> highlights;
  @override
  bool updateShouldNotify(TransitInspector oldWidget) =>
      pick != oldWidget.pick || highlights != oldWidget.highlights;
}

/// Host projections are ephemeral. Only the host knows the actual stop,
/// controller, provider, coordinates and route arguments. No JSON is read here.
class TransitBindings {
  const TransitBindings({
    required this.route,
    required this.direction,
    required this.command,
    this.stop,
    this.number,
    this.stopCount,
    this.states = const {},
    this.mapVisible = false,
    this.eta,
    this.vehicles,
    this.fleet,
  });

  final String route;
  final String direction;
  final String? stop;
  final int? number;
  final int? stopCount;
  final Set<TransitTest> states;
  final TransitCommands command;
  final bool mapVisible;
  final Widget Function(PieceEta spec)? eta;
  final Widget? vehicles;
  final WidgetBuilder? fleet;

  String read(TransitField field, AppLocalizations l10n) => switch (field) {
    TransitField.route => route,
    TransitField.direction => direction,
    TransitField.stop => stop!,
    TransitField.number => number!.toString().padLeft(2, '0'),
    TransitField.stops => l10n.packStopCount(stopCount!),
  };
}

/// A native lazy-list host may supply a single selection to preserve expansion
/// across recycling. Simple previews and bounded arrival cards use local state.
class TransitTile extends StatefulWidget {
  const TransitTile({
    required this.template,
    required this.data,
    this.selection,
    this.onFailure,
    super.key,
  }) : assert(selection == null || key != null);

  final TransitTemplate template;
  final TransitBindings data;
  final ValueNotifier<Key?>? selection;
  final VoidCallback? onFailure;

  @override
  State<TransitTile> createState() => _TransitTileState();
}

class _TransitTileState extends State<TransitTile> {
  bool _open = false;
  bool _pending = false;
  (TransitTemplate, int, double)? _lastShape;

  @override
  void didUpdateWidget(TransitTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.template != widget.template) _open = false;
  }

  void _toggle() {
    final selection = widget.selection;
    if (selection == null) {
      setState(() => _open = !_open);
    } else {
      selection.value = selection.value == widget.key ? null : widget.key;
    }
    final opened = selection == null ? _open : selection.value == widget.key;
    if (!opened) return;
    // Collapsing a taller sibling above the viewport can put the just-tapped
    // stop under the app bar. Reveal only the clipped edge, on this axis.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !(selection == null ? _open : selection.value == widget.key)) {
        return;
      }
      final position = Scrollable.maybeOf(
        context,
        axis: Axis.vertical,
      )?.position;
      final box = context.findRenderObject();
      if (position == null ||
          !position.hasContentDimensions ||
          box is! RenderBox ||
          !box.attached ||
          !box.hasSize) {
        return;
      }
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null) return;
      final start = viewport.getOffsetToReveal(box, 0).offset;
      final end = start + box.size.height - position.viewportDimension;
      final target = math.min(start, math.max(position.pixels, end));
      if ((target - position.pixels).abs() > .5) {
        position.jumpTo(
          target
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble(),
        );
      }
    });
  }

  // Check after structural changes, not on every ETA tick or countdown.
  // A disposed or superseded tile must never disable a replacement pack.
  void _watch(int mask, double width) {
    if (widget.onFailure == null) return;
    final shape = (widget.template, mask, width);
    if (_lastShape == shape) return;
    _lastShape = shape;
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (mounted && !packFrameHealthy(context)) widget.onFailure?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    final selection = widget.selection;
    if (selection == null || !widget.template.expandable) {
      return _tile(_open);
    }
    return ValueListenableBuilder(
      valueListenable: selection,
      builder: (_, value, _) => _tile(value == widget.key),
    );
  }

  Widget _tile(bool expanded) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = Theme.of(context);
      final template = widget.template;
      final data = widget.data;
      final flags = {
        ...data.states,
        if (theme.brightness == Brightness.dark) TransitTest.dark,
        if (constraints.maxWidth >= 540) TransitTest.wide,
        if (expanded) TransitTest.expanded,
      };
      var mask = 0;
      for (final test in flags) {
        if (template.tests.contains(test) || test == TransitTest.hasVehicles) {
          mask |= 1 << test.index;
        }
      }
      final layers = template.layerMask == 0
          ? 0
          : RouteLayers.watch(context) & template.layerMask;
      _watch(
        mask | (layers << TransitTest.values.length),
        constraints.maxWidth,
      );
      final renderer = _Pieces(
        theme: theme,
        l10n: AppLocalizations.of(context),
        flags: flags,
        layers: layers,
        data: data,
        scope: template.scope,
        expand: _toggle,
        inspector: context
            .dependOnInheritedWidgetOfExactType<TransitInspector>(),
        textScale: MediaQuery.textScalerOf(context).scale(16) / 16,
      );
      final root = renderer.resolve(template.root);
      if (root == null) return const SizedBox.shrink();
      final child = renderer.build(root.piece, null);
      if (template.scope == TransitScope.header) return child;
      final expands = template.tap == ItemTap.expand;
      final tap = renderer.inspector?.pick != null
          ? null
          : expands
          ? _toggle
          : data.command(TransitAction.open);
      final hint = (expands ? TransitAction.expand : TransitAction.open).label(
        renderer.l10n,
        arrival: template.scope == TransitScope.arrival,
        expanded: expanded,
      );
      return Semantics(
        container: true,
        button: true,
        expanded: expands ? expanded : null,
        onTapHint: hint,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: tap,
            borderRadius: BorderRadius.circular(renderer.radius),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

typedef _Resolved = ({TransitPiece piece, int? weight});
typedef _Paint = ({Color surface, Color foreground});

class _Pieces {
  const _Pieces({
    required this.theme,
    required this.l10n,
    required this.flags,
    required this.layers,
    required this.data,
    required this.scope,
    required this.expand,
    required this.textScale,
    required this.inspector,
  });
  final ThemeData theme;
  final AppLocalizations l10n;
  final Set<TransitTest> flags;
  final int layers;
  final TransitBindings data;
  final TransitScope scope;
  final VoidCallback expand;
  final double textScale;
  final TransitInspector? inspector;
  ColorScheme get colors => theme.colorScheme;
  double get radius => theme.extension<PackInk>()?.style.radius ?? 16;

  _Resolved? resolve(TransitPiece piece) {
    int? weight;
    while (true) {
      final when = piece.when;
      if (when != null && !when.matches(flags, layers)) {
        return null;
      }
      weight ??= piece.weight;
      if (piece is PieceUse) {
        piece = piece.body;
      } else if (piece is PieceChoice) {
        piece = piece.test.matches(flags, layers) ? piece.yes : piece.no;
      } else {
        if (piece is PieceSlot &&
            piece.kind == PieceKind.vehicles &&
            data.vehicles == null) {
          return null;
        }
        return (piece: piece, weight: weight);
      }
    }
  }

  Color _ink(PieceInk ink, _Paint? paint) {
    final normal = paint?.foreground ?? colors.onSurface;
    if (ink == PieceInk.normal) return normal;
    final color = ink == PieceInk.accent
        ? colors.primary
        : colors.onSurfaceVariant;
    return paint == null || colorContrast(color, paint.surface) >= 4.5
        ? color
        : normal;
  }

  Widget build(TransitPiece piece, _Paint? paint) {
    Widget child = _content(piece, paint);
    final picker = inspector?.pick;
    if (picker == null) return child;
    if (inspector!.highlights.contains(piece)) {
      // Decoration only: selecting a definition must not change the flex
      // calculation, branch, hit target or size of the content being edited.
      child = DecoratedBox(
        key: const ValueKey('tree-highlight'),
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(
            color: _ink(PieceInk.accent, paint),
            width: 2,
            strokeAlign: BorderSide.strokeAlignOutside,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: child,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => picker(piece),
        child: piece is PieceGroup ? child : IgnorePointer(child: child),
      ),
    );
  }

  Widget _content(TransitPiece piece, _Paint? paint) {
    switch (piece) {
      case PieceField():
        final style = switch (piece.style) {
          PieceText.caption => theme.textTheme.bodySmall,
          PieceText.body => theme.textTheme.bodyMedium,
          PieceText.title => theme.textTheme.titleMedium,
          PieceText.headline => theme.textTheme.headlineSmall,
        };
        final packStyle = theme.extension<PackInk>()?.style;
        final strong =
            packStyle?.bold == true ||
            (piece.bold ??
                (piece.style == PieceText.title ||
                    piece.style == PieceText.headline));
        final text = Text(
          data.read(piece.bind, l10n),
          key: ValueKey('transit-field-${piece.bind.name}'),
          textAlign: switch (piece.align) {
            PieceAlign.start => TextAlign.start,
            PieceAlign.center => TextAlign.center,
            PieceAlign.end => TextAlign.end,
            null => null,
          },
          style: style?.copyWith(
            fontWeight: strong
                ? FontWeight.w700
                : piece.bold == false
                ? FontWeight.normal
                : null,
            fontSize: piece.size == null
                ? null
                : piece.size! * (packStyle?.scale ?? 100) / 100,
            color: _ink(piece.ink, paint),
          ),
        );
        return piece.align == null
            ? text
            : SizedBox(width: double.infinity, child: text);
      case PieceEta():
        // Do not expose the string or seconds. Even in an accented group
        // this is the app's own stale-aware ETA widget with its own palette.
        return Align(
          widthFactor: 1,
          heightFactor: 1,
          child: SizedBox.square(
            dimension: piece.size.toDouble(),
            child: data.eta!(piece),
          ),
        );
      case PieceSlot():
        return switch (piece.kind) {
          PieceKind.vehicles => data.vehicles!,
          PieceKind.fleet => Builder(builder: data.fleet!),
          _ => Divider(
            height: 1,
            color: paint?.foreground.withValues(alpha: .25),
          ),
        };
      case PieceIcon():
        return ExcludeSemantics(
          child: Icon(
            piece.name.icon,
            color: _ink(piece.ink, paint),
            size: piece.size.toDouble(),
          ),
        );
      case PieceButton():
        return TransitActionButton(
          action: piece.action,
          onPressed: piece.action == TransitAction.expand
              ? expand
              : data.command(piece.action),
          arrival: scope == TransitScope.arrival,
          mapVisible: data.mapVisible,
          expanded: flags.contains(TransitTest.expanded),
          destination: flags.contains(TransitTest.destination),
          look: piece.look,
          color: _ink(PieceInk.accent, paint),
        );
      case PieceGroup():
        return _group(piece, paint);
      case PieceUse() || PieceChoice():
        // References have already been expanded and resolved for visibility.
        throw StateError('Unresolved transit reference');
    }
  }

  Widget _group(PieceGroup group, _Paint? inherited) {
    final items = [for (final child in group.children) ?resolve(child)];
    if (items.isEmpty) return const SizedBox.shrink();
    final _Paint? paint = switch (group.tone) {
      PieceTone.plain => inherited,
      PieceTone.ink => (surface: colors.primary, foreground: colors.onPrimary),
      PieceTone.tint => (
        surface: colors.secondaryContainer,
        foreground: colors.onSecondaryContainer,
      ),
      PieceTone.card || PieceTone.outline => (
        surface: colors.surface,
        foreground: colors.onSurface,
      ),
    };
    final gap = group.gap.toDouble();
    final alignment = switch (group.align) {
      PieceAlign.start => CrossAxisAlignment.start,
      PieceAlign.center => CrossAxisAlignment.center,
      PieceAlign.end => CrossAxisAlignment.end,
    };
    // A reusable part (or optional field) may occur twice in one group.
    // Preserve identity when a conditional sibling appears or disappears.
    final children = <Widget>[
      for (final entry in items)
        KeyedSubtree(
          key: ObjectKey(entry.piece),
          child: build(entry.piece, paint),
        ),
    ];
    Widget stack() => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: alignment,
      spacing: gap,
      children: children,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Nested insets must leave room for the native badge and tap targets.
        final inset = group.inset.toDouble();
        final side = math.min(
          inset,
          math.max(0.0, (constraints.maxWidth - 112) / 2),
        );
        final width = constraints.maxWidth - side * 2;
        final content = switch (group.kind) {
          PieceKind.wrap => Wrap(
            alignment: switch (group.align) {
              PieceAlign.start => WrapAlignment.start,
              PieceAlign.center => WrapAlignment.center,
              PieceAlign.end => WrapAlignment.end,
            },
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: gap,
            runSpacing: gap,
            children: children,
          ),
          PieceKind.row =>
            width < group.fold
                ? stack()
                : _row(items, children, width, gap, alignment) ?? stack(),
          _ => stack(),
        };
        if (group.tone == PieceTone.plain && inset == 0) return content;
        return Container(
          padding: EdgeInsets.symmetric(horizontal: side, vertical: inset),
          decoration: group.tone == PieceTone.plain
              ? null
              : BoxDecoration(
                  color: paint!.surface,
                  borderRadius: BorderRadius.circular(
                    group.radius?.toDouble() ?? radius,
                  ),
                  border: group.tone == PieceTone.outline
                      ? Border.all(color: colors.outlineVariant)
                      : null,
                ),
          child: content,
        );
      },
    );
  }

  /// Keep fixed native controls at their natural width. Only lay out once;
  /// don't ask for intrinsics or measure every string in the route. Check
  /// *each* flexible allocation so a 6:1 ratio can't starve a sibling.
  Widget? _row(
    List<_Resolved> items,
    List<Widget> children,
    double width,
    double gap,
    CrossAxisAlignment alignment,
  ) {
    var remaining = width - gap * (items.length - 1);
    var units = 0;
    final flex = <int>[];
    final minimum = <double>[];
    for (final item in items) {
      final piece = item.piece;
      final fixed = switch (piece) {
        PieceEta() => piece.size.toDouble(),
        PieceIcon() => piece.size.toDouble(),
        PieceButton(look: PieceLook.icon) => 48.0,
        PieceSlot(kind: PieceKind.vehicles) => 80.0,
        _ => null,
      };
      final weight = item.weight ?? (fixed == null ? 1 : 0);
      flex.add(weight);
      minimum.add(
        fixed ??
            (piece is PieceGroup || piece is PieceButton
                ? math.max(112.0, 80 * textScale)
                : math.max(60.0, 54 * textScale)),
      );
      if (weight == 0) remaining -= fixed!;
      units += weight;
    }
    if (remaining < 0 || !width.isFinite) return null;
    for (var i = 0; i < items.length; i++) {
      if (flex[i] > 0 && remaining * flex[i] / units < minimum[i]) return null;
    }
    return Row(
      crossAxisAlignment: alignment,
      spacing: gap,
      children: [
        for (var i = 0; i < children.length; i++)
          if (flex[i] == 0)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: minimum[i]),
              child: children[i],
            )
          else
            Expanded(flex: flex[i], child: children[i]),
      ],
    );
  }
}
