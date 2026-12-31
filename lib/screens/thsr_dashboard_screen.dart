import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../widgets/app_content_transition.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/network_recovery.dart';
import '../core/rail_line_stations.dart';
import '../core/rail_time.dart';
import '../core/request_sequence.dart';
import '../core/transit_repository.dart';
import '../core/transit_name.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/app_loading.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/rail_station_picker.dart';
import '../widgets/transit_panels.dart';
import '../widgets/transit_station_map.dart';
import '../widgets/ad_banner_widget.dart';
import '../widgets/transit_station_name.dart';

enum _ThsrPanel { timetable, seats, map }

class ThsrScreen extends StatefulWidget {
  const ThsrScreen({
    required this.isActive,
    this.showAdBanner = true,
    this.adMinimumDensity = 1,
    super.key,
  });

  final bool isActive;
  final bool showAdBanner;
  final int adMinimumDensity;

  @override
  State<ThsrScreen> createState() => _ThsrScreenState();
}

class _ThsrScreenState extends State<ThsrScreen> with NetworkRecoveryMixin {
  final TransitRepository _repo = TransitRepository.shared;

  bool _loadingStations = true;
  bool _loadingSeats = false;
  bool _searching = false;
  String? _pageError;
  String? _queryError;
  String? _seatError;
  _ThsrPanel _panel = _ThsrPanel.seats;

  List<RailStation> _stations = [];
  List<RailPickerLine> _pickerGroups = const [];
  List<RailAlert> _alerts = [];
  RailStation? _selectedStation;
  RailStation? _origin;
  RailStation? _dest;
  DateTime _date = DateTime.now();
  List<ThsrOdTrain> _results = [];
  List<ThsrSeatInfo> _seatInfos = [];
  bool _showPastTrains = false;
  bool _showPastSeats = false;

  /// Wall clock behind every "has this train left?" decision, ticked by
  /// [_clockTimer] so rows grey out between the 30s seat refreshes.
  DateTime _now = DateTime.now();

  Timer? _seatRefreshTimer;
  Timer? _clockTimer;
  final _initialDataRequest = RequestSequence();
  final _seatsRequest = RequestSequence();

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _seatRefreshTimer?.cancel();
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ThsrScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive == widget.isActive) {
      return;
    }
    if (!widget.isActive) {
      _seatRefreshTimer?.cancel();
      _seatRefreshTimer = null;
      _clockTimer?.cancel();
      _clockTimer = null;
      return;
    }
    // A tab left in the background for a while has a stale clock; catch up
    // before drawing or departed trains still look catchable.
    setState(() => _now = DateTime.now());
    _ensureClockTimer();
    if (_selectedStation != null) {
      unawaited(_loadSeats());
    } else if (!_loadingStations) {
      unawaited(_loadInitialData());
    }
  }

  /// Pure repaint tick. Separate from the seat refresh on purpose: whether a
  /// train has left changes with the clock, not with the data, so it must keep
  /// working when the network does not.
  void _ensureClockTimer() {
    if (!widget.isActive) {
      return;
    }
    _clockTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || !widget.isActive) {
        _clockTimer?.cancel();
        _clockTimer = null;
        return;
      }
      if (appIsInBackground) {
        return;
      }
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void onNetworkRestored() {
    if (!widget.isActive) return;
    if (_pageError != null) {
      unawaited(_loadInitialData());
    } else if (_selectedStation != null) {
      unawaited(_loadSeats());
    }
  }

  Future<void> _loadInitialData({bool refresh = false}) async {
    final request = _initialDataRequest.next();
    _seatsRequest.next();
    if (refresh) {
      _repo.invalidateCache('thsr_');
    }
    setState(() {
      _loadingStations = true;
      _pageError = null;
    });
    try {
      final futures = await Future.wait([
        _repo.getThsrStations(),
        _repo.getThsrAlerts(),
      ]);
      if (!mounted || !_initialDataRequest.isCurrent(request)) {
        return;
      }

      final stations = futures[0] as List<RailStation>;
      final alerts = futures[1] as List<RailAlert>;
      final selectedStation =
          _pickStation(stations, _selectedStation?.stationId) ??
          (stations.isNotEmpty ? stations.first : null);
      final origin =
          _pickStation(stations, _origin?.stationId) ??
          (stations.isNotEmpty ? stations.first : null);
      final dest =
          _pickStation(stations, _dest?.stationId) ??
          (stations.length > 1 ? stations.last : origin);

      setState(() {
        _stations = stations;
        _alerts = alerts;
        // TDX publishes no StationOfLine resource for THSR, so this always
        // collapses to a single station-id-ordered group -- which for 12
        // stations on one line is exactly the right shape anyway.
        _pickerGroups = buildRailPickerGroups(
          stations: stations,
          lines: const [],
        );
        _selectedStation = selectedStation;
        _origin = origin;
        _dest = dest;
      });
      _ensureClockTimer();
      if (selectedStation != null) {
        await _loadSeats(station: selectedStation);
      }
    } catch (error) {
      if (!mounted || !_initialDataRequest.isCurrent(request)) {
        return;
      }
      setState(
        () => _pageError = localizedFriendlyError(
          AppLocalizations.of(context),
          error,
        ),
      );
    } finally {
      if (mounted && _initialDataRequest.isCurrent(request)) {
        setState(() => _loadingStations = false);
      }
    }
  }

  RailStation? _pickStation(List<RailStation> stations, String? stationId) {
    if (stationId == null || stationId.isEmpty) {
      return null;
    }
    for (final station in stations) {
      if (station.stationId == stationId) {
        return station;
      }
    }
    return null;
  }

  Future<void> _loadSeats({
    RailStation? station,
    bool resetTimer = true,
  }) async {
    final activeStation = station ?? _selectedStation;
    if (activeStation == null) {
      return;
    }
    final request = _seatsRequest.next();
    setState(() {
      if (activeStation.stationId != _selectedStation?.stationId) {
        // Another station's trains must not stand under this one's name.
        _selectedStation = activeStation;
        _seatInfos = const [];
      }
      _loadingSeats = true;
      _seatError = null;
    });
    try {
      final seatInfos = await _repo.getThsrSeats(activeStation.stationId);
      if (!mounted || !_seatsRequest.isCurrent(request)) {
        return;
      }
      setState(() => _seatInfos = seatInfos);
      if (resetTimer && widget.isActive) {
        _seatRefreshTimer?.cancel();
        _seatRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
          if (!mounted || !widget.isActive) {
            _seatRefreshTimer?.cancel();
            _seatRefreshTimer = null;
            return;
          }
          if (appIsInBackground) {
            return;
          }
          unawaited(_loadSeats(resetTimer: false));
        });
      }
    } catch (error) {
      if (!mounted || !_seatsRequest.isCurrent(request)) {
        return;
      }
      setState(() {
        _seatError = localizedFriendlyError(
          AppLocalizations.of(context),
          error,
        );
      });
    } finally {
      if (mounted && _seatsRequest.isCurrent(request)) {
        setState(() => _loadingSeats = false);
      }
    }
  }

  Future<NearestRailStation?> _locateNearestStation() async {
    final position = await resolveUserPosition();
    return nearestRailStation(
      _stations,
      latitude: position.latitude,
      longitude: position.longitude,
    );
  }

  Future<RailStation?> _pickStationWithWheel({
    required String title,
    RailStation? initial,
    RailStation? excluded,
  }) {
    return showRailStationPicker(
      context: context,
      title: title,
      groups: _pickerGroups,
      initial: initial,
      excluded: excluded,
      onLocate: _locateNearestStation,
    );
  }

  Future<void> _chooseObservedStation() async {
    final l10n = AppLocalizations.of(context);
    final picked = await _pickStationWithWheel(
      title: l10n.thsrChooseStation,
      initial: _selectedStation,
    );
    if (picked == null || !mounted) return;
    unawaited(_loadSeats(station: picked));
  }

  Future<void> _chooseOrigin() async {
    final l10n = AppLocalizations.of(context);
    final picked = await _pickStationWithWheel(
      title: l10n.railChooseOrigin,
      initial: _origin,
      excluded: _dest,
    );
    if (picked == null || !mounted) return;
    setState(() => _origin = picked);
  }

  Future<void> _chooseDest() async {
    final l10n = AppLocalizations.of(context);
    final picked = await _pickStationWithWheel(
      title: l10n.railChooseDestination,
      initial: _dest,
      excluded: _origin,
    );
    if (picked == null || !mounted) return;
    setState(() => _dest = picked);
  }

  /// True once this timetable row's departure is behind [_now].
  ///
  /// THSR publishes no live delay feed (only seat availability), so there is
  /// no delay to fold in here -- unlike TRA.
  bool _isTrainPast(String departure, {DateTime? serviceDate}) {
    return isRailDeparturePast(
      scheduledDeparture: departure,
      serviceDate: serviceDate ?? _date,
      now: _now,
    );
  }

  Future<void> _search() async {
    if (_origin == null || _dest == null) {
      return;
    }
    setState(() {
      _searching = true;
      _queryError = null;
    });
    try {
      final dateStr =
          '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';
      final results = await _repo.getThsrOdTimetable(
        origin: _origin!.stationId,
        dest: _dest!.stationId,
        date: dateStr,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _results = results;
        // Only today has a mix worth hiding; any other date is all-past or
        // all-future, and collapsing would leave an empty list under a header.
        _showPastTrains = !_isSameDay(_date, DateTime.now());
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(
        () => _queryError = localizedFriendlyError(
          AppLocalizations.of(context),
          error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked != null && mounted) {
      setState(() {
        _date = picked;
        _showPastTrains = !_isSameDay(picked, DateTime.now());
      });
    }
  }

  static bool _isSameDay(DateTime left, DateTime right) =>
      left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;

  void _swapStations() {
    setState(() {
      final currentOrigin = _origin;
      _origin = _dest;
      _dest = currentOrigin;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final hasBackgroundImage = hasBackgroundImageForPage(
      AppControllerScope.of(context).settings,
      pageKey: 'bus',
    );
    return Scaffold(
      backgroundColor: hasBackgroundImage ? Colors.transparent : null,
      appBar: AppBar(
        title: Text(l10n.transitThsr),
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            tooltip: l10n.commonRefresh,
            onPressed: () => _loadInitialData(refresh: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: AppContentTransition(
                  state: (
                    _stations.isEmpty,
                    _stations.isEmpty && _loadingStations,
                    _stations.isEmpty && _pageError != null,
                  ),
                  child: _loadingStations && _stations.isEmpty
                      ? const AppLoadingList()
                      : _pageError != null && _stations.isEmpty
                      ? TransitErrorState(
                          message: _pageError!,
                          onRetry: () => _loadInitialData(refresh: true),
                        )
                      : RefreshIndicator(
                          onRefresh: () => _loadInitialData(refresh: true),
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            children: [
                              if (_alerts.isNotEmpty) ...[
                                RailAlertCard(alerts: _alerts),
                                const SizedBox(height: 16),
                              ],
                              TransitSegmentedControl<_ThsrPanel>(
                                segments: [
                                  TransitSegment(
                                    value: _ThsrPanel.seats,
                                    label: l10n.thsrSeats,
                                    icon: Icons
                                        .airline_seat_recline_normal_rounded,
                                  ),
                                  TransitSegment(
                                    value: _ThsrPanel.timetable,
                                    label: l10n.thsrTimetable,
                                    icon: Icons.schedule_rounded,
                                  ),
                                  TransitSegment(
                                    value: _ThsrPanel.map,
                                    label: l10n.thsrMapTitle,
                                    icon: Icons.map_rounded,
                                  ),
                                ],
                                selected: _panel,
                                onChanged: (panel) =>
                                    setState(() => _panel = panel),
                              ),
                              const SizedBox(height: 12),
                              AppContentTransition(
                                state: _panel,
                                child: switch (_panel) {
                                  _ThsrPanel.timetable => _buildTimetablePanel(
                                    theme,
                                  ),
                                  _ThsrPanel.seats => _buildSeatPanel(theme),
                                  _ThsrPanel.map => _buildMapPanel(theme),
                                },
                              ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
          if (widget.showAdBanner)
            AdBannerWidget(
              minimumDensity: widget.adMinimumDensity,
              isActive: widget.isActive,
            ),
        ],
      ),
    );
  }

  Widget _buildTimetablePanel(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final past = _results
        .where((train) => _isTrainPast(train.originDeparture))
        .toList(growable: false);
    final upcoming = _results
        .where((train) => !_isTrainPast(train.originDeparture))
        .toList(growable: false);
    final rows = [
      if (_showPastTrains)
        ...past.map((train) => _ThsrTimetableTile(train: train, isPast: true)),
      ...upcoming.map((train) => _ThsrTimetableTile(train: train)),
    ];

    return Column(
      key: const ValueKey('timetable'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RailRoutePicker(
          origin: RailStationField(
            key: const ValueKey('thsr-origin-selector'),
            label: l10n.railOrigin,
            station: _origin,
            placeholder: l10n.railChooseOrigin,
            onTap: _pickerGroups.isEmpty ? null : _chooseOrigin,
          ),
          destination: RailStationField(
            key: const ValueKey('thsr-dest-selector'),
            label: l10n.railDestination,
            station: _dest,
            placeholder: l10n.railChooseDestination,
            onTap: _pickerGroups.isEmpty ? null : _chooseDest,
          ),
          onSwap: _swapStations,
          date: l10n.scheduleDateLabel(
            _date.month,
            _date.day,
            localizedRailWeekday(l10n, _date.weekday),
          ),
          onPickDate: _pickDate,
          trailing: FilledButton.icon(
            onPressed: _searching ? null : _search,
            icon: const Icon(Icons.search_rounded),
            label: Text(l10n.thsrSearchServices),
          ),
          busy: _searching,
        ),
        if (_queryError != null) ...[
          const SizedBox(height: 12),
          Text(_queryError!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 16),
        if (_results.isEmpty)
          TransitEmptyPanel(
            icon: Icons.schedule_rounded,
            label: l10n.thsrQueryPrompt,
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              l10n.thsrServicesSummary(upcoming.length, _results.length),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (past.isNotEmpty)
            PastTrainsDisclosure(
              key: const ValueKey('thsr-past-toggle'),
              count: past.length,
              expanded: _showPastTrains,
              onToggle: () =>
                  setState(() => _showPastTrains = !_showPastTrains),
            ),
          const SizedBox(height: 8),
          if (rows.isNotEmpty) TransitListCard(children: rows),
          if (upcoming.isEmpty) ...[
            if (rows.isNotEmpty) const SizedBox(height: 12),
            TransitEmptyPanel(
              icon: Icons.nightlight_round,
              label: l10n.thsrDayDeparted,
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildSeatPanel(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final station = _selectedStation;
    final trains = _seatsByDeparture();
    final past = trains.where(_isSeatTrainPast).toList(growable: false);
    final upcoming = trains
        .where((info) => !_isSeatTrainPast(info))
        .toList(growable: false);
    final rows = [
      if (station != null) ...[
        if (_showPastSeats)
          ...past.map((info) => _seatTile(info, station, isPast: true)),
        ...upcoming.map((info) => _seatTile(info, station)),
      ],
    ];

    return Column(
      key: const ValueKey('seats'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: RailStationField(
            key: const ValueKey('thsr-observed-selector'),
            label: l10n.thsrObservedStation,
            station: station,
            placeholder: l10n.thsrChooseStation,
            onTap: _pickerGroups.isEmpty ? null : _chooseObservedStation,
          ),
        ),
        ..._buildSeatStatus(theme, gap: past.isEmpty ? 12 : 8),
        if (station == null)
          TransitEmptyPanel(
            icon: Icons.airline_seat_recline_normal_rounded,
            label: l10n.thsrSelectStationSeats,
          )
        else if (_seatInfos.isEmpty) ...[
          // While they load, "no data" would be a guess.
          if (!_loadingSeats && _seatError == null)
            TransitEmptyPanel(
              icon: Icons.airline_seat_recline_normal_rounded,
              label: l10n.thsrNoSeatData,
            ),
        ] else ...[
          if (past.isNotEmpty) ...[
            PastTrainsDisclosure(
              key: const ValueKey('thsr-seats-past-toggle'),
              count: past.length,
              expanded: _showPastSeats,
              onToggle: () => setState(() => _showPastSeats = !_showPastSeats),
            ),
            const SizedBox(height: 4),
          ],
          if (rows.isNotEmpty) TransitListCard(children: rows),
          if (upcoming.isEmpty) ...[
            if (rows.isNotEmpty) const SizedBox(height: 12),
            TransitEmptyPanel(
              icon: Icons.nightlight_round,
              label: l10n.thsrDayDeparted,
            ),
          ],
        ],
      ],
    );
  }

  /// The gap under the card above also holds the refresh bar, so rows do not
  /// jump on every 30s reload.
  List<Widget> _buildSeatStatus(ThemeData theme, {double gap = 12}) => [
    SizedBox(
      height: gap,
      child: _loadingSeats
          ? const Center(child: LinearProgressIndicator(minHeight: 2))
          : null,
    ),
    if (_seatError != null) ...[
      Text(_seatError!, style: TextStyle(color: theme.colorScheme.error)),
      const SizedBox(height: 12),
    ],
  ];

  List<ThsrSeatInfo> _seatsByDeparture() =>
      [..._seatInfos]
        ..sort((a, b) => a.departureTime.compareTo(b.departureTime));

  // Seat data is live, so it is always about today.
  bool _isSeatTrainPast(ThsrSeatInfo info) =>
      _isTrainPast(info.departureTime, serviceDate: DateTime.now());

  Widget _seatTile(
    ThsrSeatInfo info,
    RailStation station, {
    bool isPast = false,
  }) => _ThsrSeatTile(
    // Keeps a row open across refreshes, but not across stations.
    key: ValueKey('thsr-seat-${station.stationId}-${info.trainNo}'),
    info: info,
    station: station,
    isPast: isPast,
  );

  Widget _buildMapPanel(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final mapPoints = _stations
        .where((station) => station.lat != 0 || station.lon != 0)
        .map(
          (station) => TransitMapPoint(
            id: station.stationId,
            label: station.name,
            subtitle: station.nameEn,
            name: _railStationName(station),
            latitude: station.lat,
            longitude: station.lon,
            color: Colors.orange.shade700,
          ),
        )
        .toList(growable: false);

    final station = _selectedStation;
    final upcoming = _seatsByDeparture()
        .where((info) => !_isSeatTrainPast(info))
        .toList(growable: false);

    return Column(
      key: const ValueKey('map'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: TransitStationMap(
            points: mapPoints,
            selectedPointId: _selectedStation?.stationId,
            onPointSelected: (point) {
              final station = _pickStation(_stations, point.id);
              if (station != null) {
                _loadSeats(station: station);
              }
            },
            height: 360,
            emptyLabel: l10n.thsrMapNoCoordinates,
          ),
        ),
        ..._buildSeatStatus(theme),
        if (station != null)
          TransitListCard(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: TransitStationName(
                  name: _railStationName(station),
                  primaryStyle: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (upcoming.isEmpty) ...[
                if (!_loadingSeats && _seatError == null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _seatInfos.isEmpty
                          ? l10n.thsrStationNoSeats
                          : l10n.thsrDayDeparted,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ] else
                ...upcoming.take(5).map((info) => _seatTile(info, station)),
            ],
          ),
      ],
    );
  }

  TransitName _railStationName(RailStation station) => TransitName(
    zh: station.name,
    en: station.nameEn,
    stableId: station.stationId,
  );
}

class _ThsrTimetableTile extends StatelessWidget {
  const _ThsrTimetableTile({required this.train, this.isPast = false});

  final ThsrOdTrain train;
  final bool isPast;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return RailTripTile(
      departure: train.originDeparture,
      arrival: train.destArrival,
      duration: localizedRailDuration(
        l10n,
        train.originDeparture,
        train.destArrival,
      ),
      service: '${l10n.thsrTrainLabel} ${train.trainNo}',
      detail: l10n.railStationRange(train.startStation, train.endStation),
      status: isPast ? TransitStatusPill(text: l10n.railDeparted) : null,
      isPast: isPast,
    );
  }
}

class _ThsrSeatTile extends StatefulWidget {
  const _ThsrSeatTile({
    required this.info,
    required this.station,
    this.isPast = false,
    super.key,
  });

  final ThsrSeatInfo info;
  final RailStation station;

  /// Seat availability on a train that has already left is pure noise.
  final bool isPast;

  @override
  State<_ThsrSeatTile> createState() => _ThsrSeatTileState();
}

class _ThsrSeatTileState extends State<_ThsrSeatTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    final cs = theme.colorScheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final info = widget.info;
    // Each entry answers "is there a seat from here to that stop", so the last
    // one is the ride to the destination shown in this row.
    final stops = info.seatInfo;
    final canExpand = !widget.isPast && stops.isNotEmpty;
    final expanded = canExpand && _expanded;
    final foreground = widget.isPast ? cs.onSurfaceVariant : cs.onSurface;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    final timeStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: foreground,
    );

    final Widget status;
    if (widget.isPast) {
      status = TransitStatusPill(text: l10n.railDeparted);
    } else if (stops.isEmpty) {
      status = Text(l10n.thsrNoSeatField(widget.station.name), style: quiet);
    } else {
      status = Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          _SeatStatusPill(
            label: l10n.thsrStandardCar,
            value: stops.last.standardSeat,
          ),
          _SeatStatusPill(
            label: l10n.thsrBusinessCar,
            value: stops.last.businessSeat,
          ),
        ],
      );
    }
    // At very large text the pills no longer fit beside the time.
    final statusBelow = textScaler.scale(10) > 16;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    ConstrainedBox(
                      // Wide enough for any time, so the column lines up.
                      constraints: BoxConstraints(
                        minWidth:
                            textScaler.scale(timeStyle?.fontSize ?? 22) * 3,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            info.departureTime,
                            maxLines: 1,
                            softWrap: false,
                            style: timeStyle,
                          ),
                          Text(
                            info.trainNo,
                            maxLines: 1,
                            softWrap: false,
                            style: quiet,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.directionTo(info.destination),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: foreground,
                            ),
                          ),
                          if (!statusBelow) ...[
                            const SizedBox(height: 6),
                            status,
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (statusBelow) ...[const SizedBox(height: 8), status],
              ],
            ),
          ),
          if (canExpand) ...[
            const SizedBox(width: 4),
            Icon(
              expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              color: cs.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );

    if (!canExpand) {
      return MergeSemantics(child: header);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Semantics(
            button: true,
            expanded: expanded,
            onTapHint: expanded
                ? material.expandedIconTapHint
                : material.collapsedIconTapHint,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: header,
            ),
          ),
        ),
        if (expanded) _buildStops(theme, l10n, stops, stacked: statusBelow),
      ],
    );
  }

  Widget _buildStops(
    ThemeData theme,
    AppLocalizations l10n,
    List<ThsrCarSeat> stops, {
    required bool stacked,
  }) {
    final heading = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget cell(Widget child) => Padding(
      padding: EdgeInsetsDirectional.only(
        start: stacked ? 0 : 10,
        end: stacked ? 8 : 0,
        top: 3,
        bottom: 3,
      ),
      child: Align(alignment: AlignmentDirectional.centerStart, child: child),
    );
    Widget seatCell(String carType, String value) =>
        cell(_SeatStatusPill(value: value, semanticsPrefix: carType));

    final standardHeading = cell(Text(l10n.thsrStandardCar, style: heading));
    final businessHeading = cell(Text(l10n.thsrBusinessCar, style: heading));
    Widget name(ThsrCarSeat stop) =>
        Text(stop.stationName, style: theme.textTheme.bodyMedium);
    List<Widget> seats(ThsrCarSeat stop) => [
      seatCell(l10n.thsrStandardCar, stop.standardSeat),
      seatCell(l10n.thsrBusinessCar, stop.businessSeat),
    ];
    Widget pair(List<Widget> cells) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final child in cells) Expanded(child: child)],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      // At very large text three columns would squeeze the stop names, so each
      // name gets its own line above its two statuses.
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                pair([standardHeading, businessHeading]),
                for (final stop in stops) ...[
                  const SizedBox(height: 8),
                  name(stop),
                  pair(seats(stop)),
                ],
              ],
            )
          : Table(
              columnWidths: const {
                1: IntrinsicColumnWidth(),
                2: IntrinsicColumnWidth(),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(
                  children: [
                    const SizedBox.shrink(),
                    standardHeading,
                    businessHeading,
                  ],
                ),
                for (final stop in stops)
                  TableRow(children: [name(stop), ...seats(stop)]),
              ],
            ),
    );
  }
}

class _SeatStatusPill extends StatelessWidget {
  const _SeatStatusPill({
    required this.value,
    this.label,
    this.semanticsPrefix,
  });

  final String value;
  final String? label;

  /// Car type read aloud where only a column heading shows it.
  final String? semanticsPrefix;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (text, tone) = _status(l10n);
    final pill = TransitStatusPill(label: label, text: text, tone: tone);
    if (semanticsPrefix == null) {
      return pill;
    }
    return Semantics(
      label: '$semanticsPrefix $text',
      excludeSemantics: true,
      child: pill,
    );
  }

  /// The server sends O, L or X; words are accepted too. Anything else stays
  /// neutral so that it is never mistaken for a free seat.
  (String, TransitTone) _status(AppLocalizations l10n) {
    final code = value.trim().toLowerCase();
    if (code == 'x' ||
        code.contains('滿') ||
        code.contains('無') ||
        code.contains('full') ||
        code.contains('sold')) {
      return (l10n.thsrSeatSoldOut, TransitTone.negative);
    }
    if (code == 'l' ||
        code.contains('少') ||
        code.contains('緊') ||
        code.contains('limited') ||
        code.contains('few')) {
      return (l10n.thsrSeatLimited, TransitTone.warning);
    }
    if (code == 'o') {
      return (l10n.thsrSeatAvailable, TransitTone.positive);
    }
    return (code.isEmpty ? l10n.thsrNotProvided : value, TransitTone.neutral);
  }
}
