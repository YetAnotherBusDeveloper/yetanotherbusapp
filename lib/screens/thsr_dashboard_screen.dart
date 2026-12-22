import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../widgets/app_content_transition.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/rail_line_stations.dart';
import '../core/rail_time.dart';
import '../core/request_sequence.dart';
import '../core/transit_repository.dart';
import '../core/transit_name.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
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
    this.repository,
    super.key,
  });

  final bool isActive;
  final bool showAdBanner;
  final int adMinimumDensity;
  final TransitRepository? repository;

  @override
  State<ThsrScreen> createState() => _ThsrScreenState();
}

class _ThsrScreenState extends State<ThsrScreen> {
  late final TransitRepository _repo =
      widget.repository ?? TransitRepository.shared;

  bool _loadingStations = true;
  bool _loadingSeats = false;
  bool _searching = false;
  String? _pageError;
  String? _queryError;
  String? _seatError;
  _ThsrPanel _panel = _ThsrPanel.timetable;

  List<RailStation> _stations = [];
  List<RailPickerLine> _pickerGroups = const [];
  List<RailAlert> _alerts = [];
  RailStation? _selectedStation;
  RailStation? _origin;
  RailStation? _dest;
  DateTime _date = DateTime.now();
  // null means the current selection has not returned a timetable yet.
  List<ThsrOdTrain>? _results;
  List<ThsrSeatInfo> _seatInfos = [];
  bool _showPastTrains = false;

  /// Wall clock behind every "has this train left?" decision, ticked by
  /// [_clockTimer] so rows grey out between the 30s seat refreshes.
  DateTime _now = DateTime.now();

  Timer? _seatRefreshTimer;
  Timer? _clockTimer;
  final _initialDataRequest = RequestSequence();
  final _seatsRequest = RequestSequence();
  final _timetableRequest = RequestSequence();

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
        _setTimetableQuery(origin, dest, _date);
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
      _loadingSeats = true;
      _seatError = null;
    });
    try {
      final seatInfos = await _repo.getThsrSeats(activeStation.stationId);
      if (!mounted || !_seatsRequest.isCurrent(request)) {
        return;
      }
      setState(() {
        _selectedStation = activeStation;
        _seatInfos = seatInfos;
      });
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
        _selectedStation = activeStation;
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

  // Called inside setState for every station/date change, including fallback
  // selections after a station list refresh. Invalidate at edit time, not at
  // the next search: an earlier response can arrive between those two taps.
  void _setTimetableQuery(RailStation? origin, RailStation? dest, DateTime date) {
    if (origin?.stationId != _origin?.stationId ||
        dest?.stationId != _dest?.stationId ||
        !_isSameDay(date, _date)) {
      _timetableRequest.next();
      _searching = false;
      _results = null;
      _queryError = null;
      _showPastTrains = false;
    }
    _origin = origin;
    _dest = dest;
    _date = date;
  }

  Future<void> _chooseOrigin() async {
    final l10n = AppLocalizations.of(context);
    final picked = await _pickStationWithWheel(
      title: l10n.railChooseOrigin,
      initial: _origin,
      excluded: _dest,
    );
    if (picked == null || !mounted) return;
    setState(() => _setTimetableQuery(picked, _dest, _date));
  }

  Future<void> _chooseDest() async {
    final l10n = AppLocalizations.of(context);
    final picked = await _pickStationWithWheel(
      title: l10n.railChooseDestination,
      initial: _dest,
      excluded: _origin,
    );
    if (picked == null || !mounted) return;
    setState(() => _setTimetableQuery(_origin, picked, _date));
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
    final request = _timetableRequest.next();
    setState(() {
      // Only a changed station pair or day invalidates the last result.
      // Keep it available if this same-query refresh fails.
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
      if (!mounted || !_timetableRequest.isCurrent(request)) {
        return;
      }
      setState(() {
        _results = results;
        // Only today has a mix worth hiding; any other date is all-past or
        // all-future, and collapsing would leave an empty list under a header.
        _showPastTrains = !_isSameDay(_date, DateTime.now());
      });
    } catch (error) {
      if (!mounted || !_timetableRequest.isCurrent(request)) {
        return;
      }
      setState(
        () => _queryError = localizedFriendlyError(
          AppLocalizations.of(context),
          error,
        ),
      );
    } finally {
      if (mounted && _timetableRequest.isCurrent(request)) {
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
      setState(() => _setTimetableQuery(_origin, _dest, picked));
    }
  }

  static bool _isSameDay(DateTime left, DateTime right) =>
      left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;

  void _swapStations() {
    setState(() => _setTimetableQuery(_dest, _origin, _date));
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
                      ? const Center(child: CircularProgressIndicator())
                      : _pageError != null && _stations.isEmpty
                      ? TransitErrorState(
                          message: _pageError!,
                          onRetry: () => _loadInitialData(refresh: true),
                        )
                      : RefreshIndicator(
                          onRefresh: () => _loadInitialData(refresh: true),
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(16),
                            children: [
                              if (_alerts.isNotEmpty) ...[
                                RailAlertCard(alerts: _alerts),
                                const SizedBox(height: 16),
                              ],
                              _buildSeatOverview(theme),
                              const SizedBox(height: 16),
                              _ThsrPanelButtons(
                                current: _panel,
                                onChanged: (panel) =>
                                    setState(() => _panel = panel),
                              ),
                              const SizedBox(height: 16),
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

  Widget _buildSeatOverview(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final selectedStation = _selectedStation;
    final previewInfos = _seatInfos.take(3).toList(growable: false);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.thsrSeatOverview,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      // const SizedBox(height: 4),
                      // Text(
                      //   '先看站點座位餘量，再決定要不要切到時刻表查下一班。',
                      //   style: theme.textTheme.bodySmall?.copyWith(
                      //     color: theme.colorScheme.onSurfaceVariant,
                      //   ),
                      // ),
                    ],
                  ),
                ),
                if (selectedStation != null)
                  Chip(
                    avatar: const Icon(Icons.location_on_rounded, size: 18),
                    label: TransitStationName(
                      name: _railStationName(selectedStation),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            RailStationField(
              key: const ValueKey('thsr-observed-selector'),
              label: l10n.thsrObservedStation,
              station: selectedStation,
              placeholder: l10n.thsrChooseStation,
              onTap: _pickerGroups.isEmpty ? null : _chooseObservedStation,
            ),
            if (_loadingSeats) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_seatError != null) ...[
              const SizedBox(height: 12),
              Text(
                _seatError!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            if (selectedStation == null)
              Text(
                l10n.thsrSelectStationForSeats,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              )
            else if (previewInfos.isEmpty)
              Text(
                l10n.thsrNoStationSeats(selectedStation.name),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              )
            else
              Column(
                children: previewInfos
                    .map((info) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _ThsrSeatTile(
                          info: info,
                          station: selectedStation,
                          // Seat data is live, so it is always about today.
                          isPast: _isTrainPast(
                            info.departureTime,
                            serviceDate: DateTime.now(),
                          ),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimetablePanel(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final results = _results ?? const <ThsrOdTrain>[];
    final past = results
        .where((train) => _isTrainPast(train.originDeparture))
        .toList(growable: false);
    final upcoming = results
        .where((train) => !_isTrainPast(train.originDeparture))
        .toList(growable: false);

    return Column(
      key: const ValueKey('timetable'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                RailStationField(
                  key: const ValueKey('thsr-origin-selector'),
                  label: l10n.railOrigin,
                  station: _origin,
                  placeholder: l10n.railChooseOrigin,
                  onTap: _pickerGroups.isEmpty ? null : _chooseOrigin,
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    onPressed: _swapStations,
                    icon: const Icon(Icons.swap_vert_rounded),
                    tooltip: l10n.railSwapStations,
                  ),
                ),
                RailStationField(
                  key: const ValueKey('thsr-dest-selector'),
                  label: l10n.railDestination,
                  station: _dest,
                  placeholder: l10n.railChooseDestination,
                  onTap: _pickerGroups.isEmpty ? null : _chooseDest,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _pickDate,
                        icon: const Icon(Icons.calendar_today_rounded),
                        label: Text(
                          l10n.scheduleDateLabel(
                            _date.month,
                            _date.day,
                            localizedRailWeekday(l10n, _date.weekday),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _searching ? null : _search,
                      icon: _searching
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.search_rounded),
                      label: Text(l10n.thsrSearchServices),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_searching)
          TransitEmptyPanel(
            icon: Icons.schedule_rounded,
            label: l10n.traSearching,
          )
        else if (_queryError != null) ...[
          TransitErrorState(message: _queryError!, onRetry: _search),
          if (results.isNotEmpty) ...[
            Text(l10n.favoritesUpdateFailedKeepingData),
            const SizedBox(height: 10),
          ],
        ] else if (_results == null) ...[
          Text(
            l10n.thsrNotSearched,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          TransitEmptyPanel(
            icon: Icons.schedule_rounded,
            label: l10n.thsrQueryPrompt,
          ),
        ] else if (results.isEmpty)
          TransitEmptyPanel(
            icon: Icons.schedule_rounded,
            label: l10n.thsrNoServices,
          ),
        if (!_searching && results.isNotEmpty) ...[
          Text(
            l10n.thsrServicesSummary(upcoming.length, results.length),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (past.isNotEmpty) ...[
            PastTrainsDisclosure(
              key: const ValueKey('thsr-past-toggle'),
              count: past.length,
              expanded: _showPastTrains,
              onToggle: () =>
                  setState(() => _showPastTrains = !_showPastTrains),
            ),
            const SizedBox(height: 10),
            if (_showPastTrains)
              ...past.map(
                (train) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _ThsrTimetableTile(train: train, isPast: true),
                ),
              ),
          ],
          if (upcoming.isEmpty)
            TransitEmptyPanel(
              icon: Icons.nightlight_round,
              label: l10n.thsrDayDeparted,
            )
          else
            ...upcoming.map(
              (train) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ThsrTimetableTile(train: train),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildSeatPanel(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('seats'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.thsrSeatTitle,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _selectedStation == null
                          ? null
                          : () => _loadSeats(station: _selectedStation),
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(l10n.commonRefresh),
                    ),
                  ],
                ),
                // const SizedBox(height: 8),
                // Text(
                //   '這裡直接看站點即時座位資訊；想換站時，地圖面板會比較直覺。',
                //   style: theme.textTheme.bodySmall?.copyWith(
                //     color: theme.colorScheme.onSurfaceVariant,
                //   ),
                // ),
                const SizedBox(height: 16),
                RailStationField(
                  key: const ValueKey('thsr-seat-selector'),
                  label: l10n.thsrQueryStation,
                  station: _selectedStation,
                  placeholder: l10n.thsrChooseStation,
                  onTap: _pickerGroups.isEmpty ? null : _chooseObservedStation,
                ),
                if (_loadingSeats) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
              ],
            ),
          ),
        ),
        if (_seatError != null) ...[
          const SizedBox(height: 12),
          Text(_seatError!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 16),
        if (_selectedStation == null)
          TransitEmptyPanel(
            icon: Icons.airline_seat_recline_normal_rounded,
            label: l10n.thsrSelectStationSeats,
          )
        else if (_seatInfos.isEmpty)
          TransitEmptyPanel(
            icon: Icons.airline_seat_recline_normal_rounded,
            label: l10n.thsrNoSeatData,
          )
        else
          ..._seatInfos.map((info) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ThsrSeatTile(
                info: info,
                station: _selectedStation!,
                isPast: _isTrainPast(
                  info.departureTime,
                  serviceDate: DateTime.now(),
                ),
              ),
            );
          }),
      ],
    );
  }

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

    return Column(
      key: const ValueKey('map'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.thsrMapTitle,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          setState(() => _panel = _ThsrPanel.seats),
                      icon: const Icon(
                        Icons.airline_seat_recline_normal_rounded,
                      ),
                      label: Text(l10n.thsrViewSeats),
                    ),
                  ],
                ),
                // const SizedBox(height: 8),
                // Text(
                //   '點一下站點就能把下面的座位資訊切過去，動線比先選列表再回上一頁快。',
                //   style: theme.textTheme.bodySmall?.copyWith(
                //     color: theme.colorScheme.onSurfaceVariant,
                //   ),
                // ),
                const SizedBox(height: 16),
                TransitStationMap(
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
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_selectedStation != null)
          _SelectedThsrStationCard(
            station: _selectedStation!,
            loading: _loadingSeats,
            infos: _seatInfos,
            onRefresh: _loadSeats,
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

class _ThsrPanelButtons extends StatelessWidget {
  const _ThsrPanelButtons({required this.current, required this.onChanged});

  final _ThsrPanel current;
  final ValueChanged<_ThsrPanel> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: TransitPanelButton(
            icon: Icons.schedule_rounded,
            label: l10n.thsrTimetable,
            selected: current == _ThsrPanel.timetable,
            onPressed: () => onChanged(_ThsrPanel.timetable),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TransitPanelButton(
            icon: Icons.airline_seat_recline_normal_rounded,
            label: l10n.thsrSeats,
            selected: current == _ThsrPanel.seats,
            onPressed: () => onChanged(_ThsrPanel.seats),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TransitPanelButton(
            icon: Icons.map_rounded,
            label: l10n.thsrMapTitle,
            selected: current == _ThsrPanel.map,
            onPressed: () => onChanged(_ThsrPanel.map),
          ),
        ),
      ],
    );
  }
}

class _ThsrTimetableTile extends StatelessWidget {
  const _ThsrTimetableTile({required this.train, this.isPast = false});

  final ThsrOdTrain train;
  final bool isPast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    // Past rows drop the high-speed-rail amber for the app's neutral "nothing
    // useful to say" pair, rather than being wrapped in Opacity — cards are
    // already translucent when a background image is set.
    final chipBackground = isPast
        ? cs.surfaceContainerHighest
        : (isDark
              ? Colors.orange.shade900.withValues(alpha: 0.35)
              : Colors.orange.shade100);
    final chipForeground = isPast
        ? cs.onSurfaceVariant
        : (isDark ? Colors.orange.shade200 : Colors.orange.shade900);

    return Card(
      color: isPast ? cs.surfaceContainerHighest.withValues(alpha: 0.22) : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 72,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              decoration: BoxDecoration(
                color: chipBackground,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(
                    train.trainNo,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: chipForeground,
                    ),
                  ),
                  Text(
                    l10n.thsrTrainLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: chipForeground,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.railTimeRange(
                      train.originDeparture,
                      train.destArrival,
                    ),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: isPast ? cs.onSurfaceVariant : cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    l10n.railStationRange(
                      train.startStation,
                      train.endStation,
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isPast ? cs.outline : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (isPast)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.history_rounded,
                    size: 13,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    l10n.railDeparted,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              )
            else
              Text(
                 localizedRailDuration(
                   l10n,
                   train.originDeparture,
                   train.destArrival,
                 ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ThsrSeatTile extends StatelessWidget {
  const _ThsrSeatTile({
    required this.info,
    required this.station,
    this.isPast = false,
  });

  final ThsrSeatInfo info;
  final RailStation station;

  /// Seat availability on a train that has already left is pure noise.
  final bool isPast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final seat = _seatForStation();
    final chipBackground = isPast
        ? cs.surfaceContainerHighest
        : (isDark
              ? Colors.orange.shade900.withValues(alpha: 0.35)
              : Colors.orange.shade100);

    return Card(
      color: isPast ? cs.surfaceContainerHighest.withValues(alpha: 0.22) : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 58,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: chipBackground,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    info.trainNo,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isPast
                          ? cs.onSurfaceVariant
                          : (isDark
                                ? Colors.orange.shade200
                                : Colors.orange.shade900),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.thsrDepartureTime(info.departureTime),
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.directionTo(info.destination),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (seat == null)
              Text(
                l10n.thsrNoSeatField(station.name),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _SeatStatusChip(
                    label: l10n.thsrStandardCar,
                    value: seat.standardSeat,
                  ),
                  _SeatStatusChip(
                    label: l10n.thsrBusinessCar,
                    value: seat.businessSeat,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  ThsrCarSeat? _seatForStation() {
    for (final seat in info.seatInfo) {
      if (seat.stationId == station.stationId) {
        return seat;
      }
    }
    if (info.seatInfo.isEmpty) {
      return null;
    }
    return info.seatInfo.first;
  }
}

class _SeatStatusChip extends StatelessWidget {
  const _SeatStatusChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final style = _statusStyle(value);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: style.foreground.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: style.foreground,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value.isEmpty ? l10n.thsrNotProvided : value,
            style: theme.textTheme.bodySmall?.copyWith(color: style.foreground),
          ),
        ],
      ),
    );
  }

  _SeatChipStyle _statusStyle(String rawValue) {
    final value = rawValue.toLowerCase();
    if (value.contains('滿') ||
        value.contains('無') ||
        value.contains('full') ||
        value.contains('sold')) {
      return _SeatChipStyle(
        foreground: Colors.red.shade700,
        background: Colors.red.shade50,
      );
    }
    if (value.contains('少') ||
        value.contains('緊') ||
        value.contains('limited') ||
        value.contains('few')) {
      return _SeatChipStyle(
        foreground: Colors.orange.shade900,
        background: Colors.orange.shade50,
      );
    }
    return _SeatChipStyle(
      foreground: Colors.green.shade800,
      background: Colors.green.shade50,
    );
  }
}

class _SeatChipStyle {
  const _SeatChipStyle({required this.foreground, required this.background});

  final Color foreground;
  final Color background;
}

class _SelectedThsrStationCard extends StatelessWidget {
  const _SelectedThsrStationCard({
    required this.station,
    required this.loading,
    required this.infos,
    required this.onRefresh,
  });

  final RailStation station;
  final bool loading;
  final List<ThsrSeatInfo> infos;
  final Future<void> Function({RailStation? station, bool resetTimer})
  onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                       TransitStationName(
                         name: TransitName(
                           zh: station.name,
                           en: station.nameEn,
                           stableId: station.stationId,
                         ),
                         primaryStyle: theme.textTheme.titleLarge?.copyWith(
                           fontWeight: FontWeight.w700,
                         ),
                       ),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => onRefresh(station: station),
                  icon: const Icon(Icons.refresh_rounded),
                   label: Text(l10n.commonRefresh),
                ),
              ],
            ),
            if (loading) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 12),
            if (infos.isEmpty)
              Text(
                l10n.thsrStationNoSeats,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              )
            else
              ...infos.take(5).map((info) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ThsrSeatTile(info: info, station: station),
                );
              }),
          ],
        ),
      ),
    );
  }
}
