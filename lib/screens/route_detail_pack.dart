part of 'route_detail_screen.dart';

/// Header height, per-stop branches and text wrapping invalidate an index /
/// total estimate. Only while jumping, use the mounted anchors to improve the
/// next estimate. If we overshoot, bisect the bracket instead of oscillating.
/// The caller bounds attempts and finishes with native ensureVisible.
class _PackJump {
  double? _below;
  double? _above;

  bool advance(
    ScrollController? controller,
    List<StopInfo> stops,
    Map<(int, int), GlobalKey> keys,
    int pathId,
    int stopId,
    double alignment,
  ) {
    if (controller == null || controller.positions.length != 1) return false;
    final position = controller.position;
    if (!position.hasContentDimensions || position.maxScrollExtent <= 0) {
      return false;
    }
    final target = stops.indexWhere((stop) => stop.stopId == stopId);
    if (target == -1) return false;
    var first = -1;
    var last = -1;
    double start = 0;
    double end = 0;
    for (final (i, stop) in stops.indexed) {
      final child = keys[(pathId, stop.stopId)]?.currentContext
          ?.findRenderObject();
      if (child is! RenderBox || !child.attached || !child.hasSize) continue;
      final viewport = RenderAbstractViewport.maybeOf(child);
      if (viewport == null) continue;
      final offset = viewport.getOffsetToReveal(child, 0).offset;
      if (first == -1) {
        first = i;
        start = offset;
      }
      end = offset + child.size.height;
      last = i;
    }
    if (first == -1 || end <= start) return false;
    final stride = (end - start) / (last - first + 1);
    var estimate =
        start +
        (target - first + alignment) * stride -
        alignment * position.viewportDimension;
    if (target < first) {
      _above = position.pixels;
    } else if (target > last) {
      _below = position.pixels;
    }
    final low = _below;
    final high = _above;
    if (low != null && high != null && low < high) {
      estimate = (low + high) / 2;
    }
    final next = estimate.clamp(0.0, position.maxScrollExtent).toDouble();
    if (!next.isFinite || (next - position.pixels).abs() < 1) return false;
    controller.jumpTo(next);
    return true;
  }
}

/// Keep vehicle presence, the native selector and the fleet strip on the
/// same freshness contract, even if a refresh stalls or a branch hides the
/// strip. Only mounted headers and stops with a report need an alarm. This
/// never advances an observation or triggers a network or location request.
class _PackVehicleWindow extends StatefulWidget {
  const _PackVehicleWindow({required this.stops, required this.builder});
  final List<StopInfo> stops;
  final Widget Function(List<StopInfo> live) builder;

  @override
  State<_PackVehicleWindow> createState() => _PackVehicleWindowState();
}

class _PackVehicleWindowState extends State<_PackVehicleWindow> {
  Timer? _alarm;
  List<StopInfo> _live = const [];

  @override
  void initState() {
    super.initState();
    _sync(DateTime.now());
  }

  @override
  void didUpdateWidget(_PackVehicleWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stops != widget.stops) _sync(DateTime.now());
  }

  void _sync(DateTime now) {
    _alarm?.cancel();
    DateTime? next;
    final live = <StopInfo>[];
    for (final stop in widget.stops) {
      if (stop.buses.isEmpty) continue;
      final observed = stopRealtimeUpdatedAt(stop, now: now);
      if (observed != null) {
        final until = observed.add(maxRealtimeStopAge);
        if (until.isBefore(now)) continue;
        if (next == null || until.isBefore(next)) next = until;
      }
      live.add(stop);
    }
    _live = live;
    if (next == null) return;
    final deadline = next.add(const Duration(milliseconds: 1));
    _alarm = Timer(deadline.difference(now), () {
      if (!mounted) return;
      final clock = DateTime.now();
      setState(() => _sync(clock.isBefore(deadline) ? deadline : clock));
    });
  }

  @override
  void dispose() {
    _alarm?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_live);
}

/// Projection and gesture adapter only. Fetching, scrolling, path selection,
/// permissions, trip ownership, the actual map and all dialogs still belong
/// to the one live RouteDetailScreen. Never pass these objects into JSON.
extension _RoutePackHost on _RouteDetailScreenState {
  // Seed harmonization and contrast checks depend on the host theme and
  // authored palette, not on each location, ETA or family response.
  ThemeData? _routeTheme(PackActivation? entry, ThemeData base) {
    if (entry == null) {
      _routePalette = null;
      return null;
    }
    final style = entry.pack.theme;
    final cached = _routePalette;
    if (cached != null &&
        identical(cached.base, base) &&
        cached.style == style) {
      return cached.resolved;
    }
    final resolved = style.resolve(base);
    _routePalette = (style: style, base: base, resolved: resolved);
    return resolved;
  }

  /// Keep the first fully visible stop in place when a layer changes the
  /// heights of rows above it. At the top, don't scroll past the header.
  void _holdVisiblePackStop() {
    final pathId = _currentPathId;
    final controller = _scrollControllers[pathId];
    final entry = AppControllerScope.read(context).uiPacks.activation;
    if (entry == null ||
        pathId == null ||
        controller == null ||
        controller.positions.length != 1 ||
        !_packIsCurrent(entry, pathId)) {
      return;
    }
    final pos = controller.position;
    if (!pos.hasContentDimensions || pos.pixels <= pos.minScrollExtent + 1) {
      return;
    }
    for (final stop in _currentPathStops) {
      final key = _stopKeys[(pathId, stop.stopId)];
      final child = key?.currentContext?.findRenderObject();
      if (child is! RenderBox || !child.attached || !child.hasSize) continue;
      final viewport = RenderAbstractViewport.maybeOf(child);
      if (viewport == null) continue;
      final oldY = viewport.getOffsetToReveal(child, 0).offset - pos.pixels;
      if (oldY < 0 || oldY >= pos.viewportDimension) continue;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_packIsCurrent(entry, pathId) ||
            controller.positions.length != 1 ||
            controller.position != pos ||
            !pos.hasContentDimensions) {
          return;
        }
        final current = key?.currentContext?.findRenderObject();
        if (current is! RenderBox || !current.attached || !current.hasSize) {
          unawaited(
            _scrollToStop(
              pathId,
              stop.stopId,
              alignment: 0,
              duration: Duration.zero,
            ),
          );
          return;
        }
        final view = RenderAbstractViewport.maybeOf(current);
        if (view == null) return;
        final next = view.getOffsetToReveal(current, 0).offset - oldY;
        if (next.isFinite && (next - pos.pixels).abs() > 1) {
          controller.jumpTo(
            next.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble(),
          );
        }
      });
      break;
    }
  }

  bool get _packHasMap =>
      MediaQuery.sizeOf(context).width >=
          _RouteDetailScreenState._wideLayoutBreakpoint &&
      _showWideMapPanel;

  bool _packIsCurrent(PackActivation entry, int pathId) =>
      mounted &&
      _appIsForeground &&
      _isRouteVisible &&
      _route?.isCurrent != false &&
      _tabController?.indexIsChanging == false &&
      _currentPathId == pathId &&
      identical(AppControllerScope.read(context).uiPacks.activation, entry);

  Future<void> _restoreRoute(PackActivation entry) async {
    final library = AppControllerScope.read(context).uiPacks;
    try {
      await library.useOriginal(ifCurrent: entry);
    } on PackLibraryError catch (error) {
      if (mounted) packFailure(context, error);
    }
  }

  Widget _packStrip(
    PackActivation entry,
    AppController controller,
    RouteDetailData detail,
    Widget tabs,
  ) {
    final selected = _currentPathId!;
    return PackRouteStrip(
      plan: entry.pack.route!,
      choices: [
        for (final path in detail.paths)
          (id: path.pathId, name: _displayPathName(context, path)),
      ],
      selected: selected,
      select: (pathId) {
        if (_packIsCurrent(entry, selected) &&
            _detail!.paths.any((path) => path.pathId == pathId)) {
          _handleMapPathSelection(pathId);
        }
      },
      tabs: tabs,
      command: _packCommands(entry, controller, selected),
      mapVisible: _packHasMap,
      restore: () => unawaited(_restoreRoute(entry)),
    );
  }

  Set<TransitTest> _packStates(AppController controller, int pathId) => {
    if (!_hasCompletedInitialRealtime) TransitTest.loading,
    if (controller.settings.enableRouteBackgroundMonitor)
      TransitTest.tripEnabled,
    if (_currentPathId == pathId && _destinationStopId != null)
      TransitTest.hasDestination,
    if (_currentPathId == pathId && _backgroundTripMonitorPaused)
      TransitTest.paused,
  };

  Widget _packHeader(
    PackActivation entry,
    ThemeData theme,
    AppController controller,
    RouteDetailData detail,
    PathInfo path,
    List<StopInfo> stops,
  ) {
    final template = entry.pack.route!.header!;
    final pathId = path.pathId;
    void jump(int id) {
      if (!_packIsCurrent(entry, pathId)) return;
      final current = _findStopById(_currentPathStops, id);
      if (current == null ||
          current.buses.isEmpty ||
          isStopRealtimeStale(current)) {
        return;
      }
      unawaited(_scrollToStop(pathId, id));
    }

    Widget header(List<StopInfo> live) => Theme(
      data: theme,
      child: Material(
        color: theme.scaffoldBackgroundColor,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TransitTile(
            key: ValueKey(('header', entry, pathId)),
            template: template,
            onFailure: () => unawaited(controller.uiPacks.recover(entry)),
            data: TransitBindings(
              route: detail.route.transitName.displayForLocale(
                Localizations.localeOf(context).toLanguageTag(),
              ),
              direction: _displayPathName(context, path),
              stopCount: stops.length,
              states: {
                ..._packStates(controller, pathId),
                if (live.isNotEmpty) TransitTest.hasVehicles,
              },
              command: _packCommands(entry, controller, pathId),
              mapVisible: _packHasMap,
              fleet: (_) => PackFleet(
                positions: [
                  for (final stop in live)
                    (
                      name: _displayStopName(context, stop),
                      count: stop.buses.length,
                      jump: () => jump(stop.stopId),
                    ),
                ],
                loading: !_hasCompletedInitialRealtime,
              ),
            ),
          ),
        ),
      ),
    );
    if (!template.hasFleet &&
        !template.tests.contains(TransitTest.hasVehicles)) {
      return header(const []);
    }
    return _PackVehicleWindow(stops: stops, builder: header);
  }

  Widget _packStop(
    PackActivation entry,
    ThemeData theme,
    AppController controller,
    RouteDetailData detail,
    PathInfo path,
    List<StopInfo> stops,
    int index,
  ) {
    final stop = stops[index];
    final pathId = path.pathId;
    final l10n = AppLocalizations.of(context);
    final nearest = _isNearestStop(stop);
    final alert = _stopHasAlert(stop);
    final destination = _isDestinationStop(stop);
    // Never project GPS-derived boarding candidates to conditional branches.
    final boarding =
        _currentPathId == pathId && _riderPickedBoardingStopId == stop.stopId;
    final style = entry.pack.theme;
    final item = entry.pack.route!.item;
    final name = _displayStopName(context, stop);
    final host = Theme.of(context);
    Widget row(Widget? vehicle) => Theme(
      data: theme,
      child: PackRouteStop(
        key: ValueKey('route-detail-stop-$pathId-${stop.stopId}'),
        item: item,
        identity: ValueKey((entry, pathId, stop.stopId)),
        selection: _expandedPackStop ??= ValueNotifier<Key?>(null),
        highlight:
            _isInitialStop(stop) || destination || _stopHasPinnedBus(stop),
        onFailure: () => unawaited(controller.uiPacks.recover(entry)),
        signals: [
          if (nearest)
            RouteSignal(
              Icons.gps_fixed_rounded,
              l10n.routeDetailNearestStop,
              hint: l10n.routeDetailNearestStopValue(name),
              key: const ValueKey('route-detail-nearest-stop-status'),
            ),
          if (boarding)
            RouteSignal(
              Icons.login_rounded,
              l10n.packBoardHere,
              hint: l10n.routeDetailBoardingStopValue(name),
            ),
          if (destination)
            RouteSignal(
              Icons.flag_rounded,
              l10n.packExitHere,
              hint: l10n.routeDetailDestinationValue(name),
            ),
          if (alert)
            RouteSignal(
              Icons.warning_amber_rounded,
              l10n.routeDetailOperationsNotice,
              onTap: _showAlertsDialog,
              warning: true,
            ),
        ],
        data: TransitBindings(
          route: detail.route.transitName.displayForLocale(
            Localizations.localeOf(context).toLanguageTag(),
          ),
          direction: _displayPathName(context, path),
          stop: name,
          number: index + 1,
          stopCount: stops.length,
          mapVisible: _packHasMap,
          states: {
            ..._packStates(controller, pathId),
            if (index == 0) TransitTest.first,
            if (index == stops.length - 1) TransitTest.last,
            if (index.isEven) TransitTest.odd,
            if (boarding) TransitTest.boarding,
            if (destination) TransitTest.destination,
            if (alert) TransitTest.hasAlert,
            if (vehicle != null) TransitTest.hasVehicles,
          },
          command: _packCommands(
            entry,
            controller,
            pathId,
            stopId: stop.stopId,
          ),
          vehicles: vehicle == null ? null : Theme(data: host, child: vehicle),
          eta: (spec) => EtaBadge(
            stop: stop,
            alwaysShowSeconds: controller.settings.alwaysShowSeconds,
            isLoading: !_hasCompletedInitialRealtime,
            style: style.rowStyle(DepartureLayout.lines, spec.times),
            size: spec.size.toDouble(),
          ),
        ),
      ),
    );
    if (stop.buses.isEmpty) return row(null);
    return _PackVehicleWindow(
      stops: [stop],
      builder: (live) => row(
        live.isEmpty
            ? null
            : _buildVehicleTrailingStatus(
                context,
                host,
                stop,
                isNearest: nearest,
                standalone: true,
              ),
      ),
    );
  }

  TransitCommands _packCommands(
    PackActivation entry,
    AppController controller,
    int pathId, {
    int? stopId,
  }) {
    bool available(TransitAction action) => switch (action) {
      TransitAction.expand => false, // Local to the template.
      TransitAction.open ||
      TransitAction.favorite ||
      TransitAction.schedule => stopId != null,
      TransitAction.nextDirection => (_detail?.paths.length ?? 0) > 1,
      TransitAction.map || TransitAction.saveRoute =>
        _detail?.route.routeId.trim().isNotEmpty ?? false,
      TransitAction.info => _detail != null,
      TransitAction.trip || TransitAction.remind =>
        controller.settings.enableRouteBackgroundMonitor &&
            _currentPathStops.isNotEmpty &&
            (action == TransitAction.trip || stopId != null),
      TransitAction.jumpDestination =>
        _currentPathId == pathId && _destinationStopId != null,
    };
    return (action) {
      if (!available(action)) return null;
      return () {
        if (!_packIsCurrent(entry, pathId) || !available(action)) return;
        // Re-resolve by identity, never by index or the snapshot in a closure.
        final stop = _findStopById(_currentPathStops, stopId);
        if (stopId != null && stop == null) return;
        _playSelectionHaptic();
        switch (action) {
          case TransitAction.open:
            unawaited(_openStopActionsWithShortcut(stop!));
          case TransitAction.favorite:
            unawaited(_handleFavorite(stop!));
          case TransitAction.schedule:
            unawaited(_openStopScheduleDrawer(stop!));
          case TransitAction.remind:
            unawaited(_confirmPackReminder(entry, stop!));
          case TransitAction.nextDirection:
            final paths = _detail!.paths;
            final next = (_tabController!.index + 1) % paths.length;
            _handleMapPathSelection(paths[next].pathId);
          case TransitAction.map:
            _toggleRouteMap();
          case TransitAction.info:
            unawaited(_openRouteInfo(_detail!));
          case TransitAction.saveRoute:
            unawaited(_handleRouteFavorite());
          case TransitAction.trip:
            _scaffoldKey.currentState?.openEndDrawer();
          case TransitAction.jumpDestination:
            unawaited(_scrollToStop(pathId, _destinationStopId!));
          case TransitAction.expand:
            break;
        }
      };
    };
  }

  /// A direct button is not the original two-step stop menu. Get explicit
  /// consent outside the themed subtree before changing any trip state.
  Future<void> _confirmPackReminder(PackActivation entry, StopInfo stop) async {
    final previous = _destinationStopId;
    final session = _tripSessionId;
    final l10n = AppLocalizations.of(context);
    final verb = _isDestinationStop(stop)
        ? l10n.routeDetailClearDestinationAlert
        : l10n.stopActionSetDestination;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(verb),
        content: Text(_displayStopName(dialog, stop)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('route-pack-confirm-reminder'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(verb),
          ),
        ],
      ),
    );
    if (!mounted ||
        result != true ||
        !_packIsCurrent(entry, stop.pathId) ||
        previous != _destinationStopId ||
        session != _tripSessionId ||
        !AppControllerScope.read(
          context,
        ).settings.enableRouteBackgroundMonitor) {
      return;
    }
    final current = _findStopById(_currentPathStops, stop.stopId);
    if (current != null && current.stopName == stop.stopName) {
      await _handleDestinationAction(current);
    }
  }
}
