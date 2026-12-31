import 'package:flutter/material.dart';

import '../core/models.dart' show StopInfo;
import '../l10n/app_localizations.dart';
import '../widgets/eta_badge.dart';
import 'pack.dart';
import 'pack_arrival.dart';
import 'pack_messages.dart';
import 'pack_route.dart';
import 'pack_theme.dart';
import 'route_layers.dart';
import 'transit_actions.dart';
import 'transit_view.dart';

/// Only synthetic data and in-memory interaction state. There is deliberately
/// no app controller, repository, permission, map view or trip service here.
enum SampleRide {
  waiting,
  riding,
  paused,
  loading,
  quiet,
  disabled;

  String label(AppLocalizations l10n) => switch (this) {
    waiting => l10n.packSampleWaiting,
    riding => l10n.packSampleRiding,
    paused => l10n.packSamplePaused,
    loading => l10n.packSampleLoading,
    quiet => l10n.packSampleQuiet,
    disabled => l10n.packSampleDisabled,
  };
}

class PackRoutePreview extends StatefulWidget {
  const PackRoutePreview({
    required this.pack,
    this.initial = SampleRide.waiting,
    this.onFailure,
    super.key,
  });
  final UiPack pack;
  final SampleRide initial;
  final VoidCallback? onFailure;
  @override
  State<PackRoutePreview> createState() => _PackRoutePreviewState();
}

class _PackRoutePreviewState extends State<PackRoutePreview>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(_updatePath);
  final _expanded = ValueNotifier<Key?>(null);
  final _anchors = <(int, int), GlobalKey>{};
  late SampleRide _ride = widget.initial;
  int _path = 0;
  int? _target;

  void _updatePath() {
    if (_path == _tabs.index) return;
    setState(() {
      _path = _tabs.index;
      _target = null;
    });
    _expanded.value = null;
  }

  @override
  void dispose() {
    _tabs.dispose();
    _expanded.dispose();
    super.dispose();
  }

  void _jump(int index) {
    final anchor = _anchors[(_path, index)]?.currentContext;
    if (anchor != null) Scrollable.ensureVisible(anchor, alignment: .4);
  }

  void _setRide(SampleRide next, [int? index]) => setState(() {
    _target = index;
    _ride = next;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final plan = widget.pack.route!;
    final host = Theme.of(context);
    final theme = widget.pack.theme.resolve(host);
    final chrome = widget.pack.theme.chrome(host);
    final paths = [l10n.packSampleSixth, l10n.packSampleStop];
    final samples = [
      for (var i = 0; i < 2; i++)
        _RouteSample(
          context: context,
          pack: widget.pack,
          ride: _ride,
          path: i,
          target: _target,
          expanded: _expanded,
          onJump: _jump,
          onDirection: () => _tabs.animateTo(1 - i),
          onSet: _setRide,
          onFailure: widget.onFailure,
        ),
    ];
    final strip = PackRouteStrip(
      plan: plan,
      choices: [
        for (final (i, name) in paths.indexed)
          (id: i, name: l10n.packDirectionExample(name)),
      ],
      selected: _path,
      select: (i) => _tabs.animateTo(i),
      tabs: TabBar(
        controller: _tabs,
        isScrollable: true,
        tabAlignment: TabAlignment.center,
        tabs: [
          for (final name in paths) Tab(text: l10n.packDirectionExample(name)),
        ],
      ),
      mapVisible: false,
      command: samples[_path].commands(),
    );
    final page = Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('307'),
            Text(
              '${l10n.packSample}（${_ride.label(l10n)}）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: chrome.textTheme.bodySmall?.copyWith(
                color: chrome.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<SampleRide>(
            key: const ValueKey('route-sample-status'),
            tooltip: l10n.packSampleStatus,
            icon: const Icon(Icons.tune_rounded),
            onSelected: _setRide,
            itemBuilder: (_) => [
              for (final mode in SampleRide.values)
                CheckedPopupMenuItem(
                  key: ValueKey('route-sample-${mode.name}'),
                  value: mode,
                  checked: _ride == mode,
                  child: Text(mode.label(l10n)),
                ),
            ],
          ),
        ],
      ),
      body: RouteLayers(
        layers: plan.layers,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              if (plan.directions != DirectionStrip.bottom) strip,
              Expanded(
                child: Theme(
                  data: theme,
                  child: Material(
                    color: theme.scaffoldBackgroundColor,
                    child: TabBarView(
                      controller: _tabs,
                      children: [
                        // Six synthetic stops per direction; the production
                        // route uses its existing indexed, lazy scroll host.
                        for (final sample in samples)
                          SingleChildScrollView(
                            key: PageStorageKey('route-sample-${sample.path}'),
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (plan.header != null) ...[
                                  sample.header(),
                                  const SizedBox(height: 10),
                                ],
                                for (
                                  var i = 0;
                                  i < sample.names.length;
                                  i++
                                ) ...[
                                  if (i != 0)
                                    SizedBox(height: plan.gap.toDouble()),
                                  KeyedSubtree(
                                    key: _anchors.putIfAbsent((
                                      sample.path,
                                      i,
                                    ), GlobalKey.new),
                                    child: sample.row(i),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (plan.directions == DirectionStrip.bottom) strip,
            ],
          ),
        ),
      ),
    );
    return Theme(data: chrome, child: page);
  }
}

/// A focused, interactive slice of the same sample for the visual editor.
class TransitSample extends StatefulWidget {
  const TransitSample({
    required this.pack,
    required this.scope,
    required this.ride,
    this.stopIndex,
    this.allStops = false,
    super.key,
  });
  final UiPack pack;
  final TransitScope scope;
  final SampleRide ride;

  /// null follows the selected destination or the boarding stop.
  final int? stopIndex;
  final bool allStops;

  static List<String> stops(AppLocalizations l10n) => [
    l10n.packSampleStop,
    l10n.packSampleStopTwo,
    l10n.packSampleThird,
    l10n.packSampleFourth,
    l10n.packSampleFifth,
    l10n.packSampleSixth,
  ];

  @override
  State<TransitSample> createState() => _TransitSampleState();
}

class _TransitSampleState extends State<TransitSample> {
  final _expanded = ValueNotifier<Key?>(null);
  @override
  void dispose() {
    _expanded.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sample = _RouteSample(
      context: context,
      pack: widget.pack,
      ride: widget.ride,
      path: 0,
      expanded: _expanded,
    );
    final theme = widget.pack.theme.resolve(Theme.of(context));
    return Theme(
      data: theme,
      child: Material(
        color: theme.scaffoldBackgroundColor,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: switch (widget.scope) {
            TransitScope.header => sample.header(),
            TransitScope.stop when widget.allStops => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: widget.pack.route!.gap.toDouble(),
              children: [
                for (var i = 0; i < sample.names.length; i++) sample.row(i),
              ],
            ),
            TransitScope.stop => sample.row(
              widget.stopIndex ?? sample.destination ?? 1,
            ),
            TransitScope.arrival => sample.arrival(widget.stopIndex ?? 1),
          },
        ),
      ),
    );
  }
}

class _RouteSample {
  _RouteSample({
    required this.context,
    required this.pack,
    required this.ride,
    required this.path,
    required this.expanded,
    this.target,
    this.onJump,
    this.onDirection,
    this.onSet,
    this.onFailure,
  });
  final BuildContext context;
  final UiPack pack;
  final SampleRide ride;
  final int path;
  final int? target;
  final ValueNotifier<Key?> expanded;
  final ValueChanged<int>? onJump;
  final VoidCallback? onDirection;
  final void Function(SampleRide, [int?])? onSet;
  final VoidCallback? onFailure;
  late final l10n = AppLocalizations.of(context);
  late final names = TransitSample.stops(l10n);
  String name(int index) => names[path == 0 ? index : names.length - 1 - index];
  String get direction => l10n.packDirectionExample(name(names.length - 1));
  int? get destination => switch (ride) {
    SampleRide.riding || SampleRide.paused => target ?? 4,
    _ => null,
  };
  bool get loading => ride == SampleRide.loading;
  bool get reports => !loading && ride != SampleRide.quiet;
  bool vehicle(int index) => reports && (index == 1 || index == 4);

  TransitCommands commands([int? index]) => (action) {
    final dest = destination;
    if (ride == SampleRide.disabled &&
        (action == TransitAction.trip || action == TransitAction.remind)) {
      return null;
    }
    if (action == TransitAction.jumpDestination && dest == null) return null;
    return () {
      if (action == TransitAction.nextDirection && onDirection != null) {
        onDirection!();
      } else if (action == TransitAction.jumpDestination &&
          dest != null &&
          onJump != null) {
        onJump!(dest);
      } else if (action == TransitAction.remind &&
          onSet != null &&
          index != null) {
        onSet!(dest == index ? SampleRide.waiting : SampleRide.riding, index);
        packNotice(context, l10n.packSampleOnly);
      } else {
        packNotice(context, l10n.packPreviewOnly(action.label(l10n)));
      }
    };
  };

  Set<TransitTest> states([int? index]) => {
    if (ride != SampleRide.disabled) TransitTest.tripEnabled,
    if (loading) TransitTest.loading,
    if (index == null ? reports : vehicle(index)) TransitTest.hasVehicles,
    if (destination != null) TransitTest.hasDestination,
    if (ride == SampleRide.paused) TransitTest.paused,
    if (index != null) ...{
      if (index == 0) TransitTest.first,
      if (index == names.length - 1) TransitTest.last,
      if (index.isEven) TransitTest.odd,
      if (index == 1) TransitTest.boarding,
      if (index == destination) TransitTest.destination,
      if (index == 2) TransitTest.hasAlert,
    },
  };

  Widget header() => TransitTile(
    template: pack.route!.header!,
    onFailure: onFailure,
    data: TransitBindings(
      route: '307',
      direction: direction,
      stopCount: names.length,
      states: states(),
      command: commands(),
      fleet: (_) => PackFleet(
        loading: loading,
        positions: [
          for (final i in [1, 4])
            if (vehicle(i))
              (
                name: name(i),
                count: i == 1 ? 2 : 1,
                jump: () {
                  if (onJump == null) {
                    packNotice(context, l10n.packSampleBus(name(i)));
                  } else {
                    onJump!(i);
                  }
                },
              ),
        ],
      ),
    ),
  );

  Widget _badge(int index, double size, DepartureStyle style) => EtaBadge(
    stop: StopInfo(
      routeKey: 0,
      pathId: path,
      stopId: index,
      sequence: index + 1,
      stopName: name(index),
      lon: 0,
      lat: 0,
      sec: reports ? (index % 3 + 1) * 120 : null,
    ),
    alwaysShowSeconds: false,
    size: size,
    isLoading: loading,
    style: style,
  );

  Widget arrival(int index) => packArrival(
    pack: pack,
    route: '307',
    stop: name(index),
    direction: direction,
    badge: (size, style) => _badge(index, size, style),
    open: () => packNotice(context, l10n.packSampleOnly),
  );

  Widget row(int index) => PackRouteStop(
    key: ValueKey('route-sample-stop-$path-$index'),
    item: pack.route!.item,
    identity: ValueKey((path, index)),
    selection: expanded,
    highlight: index == destination,
    onFailure: onFailure,
    signals: [
      if (index == 1)
        RouteSignal(
          Icons.login_rounded,
          l10n.packBoardHere,
          hint: l10n.routeDetailBoardingStopValue(name(index)),
        ),
      if (index == destination)
        RouteSignal(
          Icons.flag_rounded,
          l10n.packExitHere,
          hint: l10n.routeDetailDestinationValue(name(index)),
        ),
      if (index == 2)
        RouteSignal(
          Icons.warning_amber_rounded,
          l10n.routeDetailOperationsNotice,
          warning: true,
          onTap: () => packNotice(context, l10n.packSampleOnly),
        ),
    ],
    data: TransitBindings(
      route: '307',
      stop: name(index),
      direction: direction,
      number: index + 1,
      stopCount: names.length,
      states: states(index),
      eta: (spec) => _badge(
        index,
        spec.size.toDouble(),
        pack.theme.rowStyle(DepartureLayout.lines, spec.times),
      ),
      vehicles: vehicle(index)
          ? IconButton.filledTonal(
              tooltip: l10n.packSampleBus(name(index)),
              onPressed: () => packNotice(context, l10n.packSampleOnly),
              icon: const Icon(Icons.directions_bus_rounded),
            )
          : null,
      command: commands(index),
    ),
  );
}
