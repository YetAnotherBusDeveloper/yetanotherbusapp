import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';

/// At most three display bits for one route visit. Nothing is shared with
/// another route, a preview, a home flag, a transport service or storage.
class RouteLayers extends StatefulWidget {
  const RouteLayers({
    required this.layers,
    required this.child,
    this.beforeChange,
    super.key,
  });
  final List<PackLayer> layers;
  final Widget child;
  final VoidCallback? beforeChange;

  static int watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LayerValues>()?.bits ?? 0;

  @override
  State<RouteLayers> createState() => _RouteLayersState();
}

class _RouteLayersState extends State<RouteLayers> {
  int get _initial {
    var result = 0;
    for (final (i, layer) in widget.layers.indexed) {
      if (layer.initial) result |= 1 << i;
    }
    return result;
  }

  late int _bits = _initial;

  @override
  void didUpdateWidget(RouteLayers oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.layers, widget.layers)) _bits = _initial;
  }

  void _toggle(int i) {
    if (!mounted || i < 0 || i >= widget.layers.length) return;
    widget.beforeChange?.call();
    setState(() => _bits ^= 1 << i);
  }

  @override
  Widget build(BuildContext context) => _LayerValues(
    bits: _bits,
    layers: widget.layers,
    toggle: _toggle,
    child: widget.child,
  );
}

class _LayerValues extends InheritedWidget {
  const _LayerValues({
    required this.bits,
    required this.layers,
    required this.toggle,
    required super.child,
  });
  final int bits;
  final List<PackLayer> layers;
  final ValueChanged<int> toggle;
  @override
  bool updateShouldNotify(_LayerValues oldWidget) =>
      bits != oldWidget.bits || !listEquals(layers, oldWidget.layers);
}

/// Untrusted labels are only visible under a host-owned "Display layers"
/// heading. Even if a label resembles a command, it can only flip a bit.
class RouteLayerMenu extends StatelessWidget {
  const RouteLayerMenu({super.key});

  @override
  Widget build(BuildContext context) {
    final values = context.dependOnInheritedWidgetOfExactType<_LayerValues>();
    if (values == null || values.layers.isEmpty) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final width = math.min(252.0, MediaQuery.sizeOf(context).width * .68);
    return MenuAnchor(
      consumeOutsideTap: true,
      builder: (_, menu, _) => IconButton(
        key: const ValueKey('route-layers'),
        tooltip: l.packLayers,
        icon: const Icon(Icons.layers_outlined),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.packLayers,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  l.packLayerHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        for (final (i, layer) in values.layers.indexed)
          Semantics(
            checked: values.bits & (1 << i) != 0,
            child: MenuItemButton(
              key: ValueKey('route-layer-${layer.key}'),
              onPressed: () => values.toggle(i),
              leadingIcon: Icon(
                values.bits & (1 << i) != 0
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width - 28),
                child: Text(layer.label.inLanguage(language)),
              ),
            ),
          ),
      ],
    );
  }
}
