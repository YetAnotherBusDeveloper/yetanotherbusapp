import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../app/bus_app.dart';
import '../widgets/app_content_transition.dart';
import '../core/app_lifecycle_gate.dart';
import '../core/metro_direction.dart';
import '../core/nearest_metro_station.dart';
import '../core/network_recovery.dart';
import '../core/request_sequence.dart';
import '../core/transit_repository.dart';
import '../core/transit_name.dart';
import '../core/user_location.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/app_loading.dart';
import '../widgets/background_image_wrapper.dart';
import '../widgets/eta_badge.dart';
import '../widgets/transit_panels.dart';
import '../widgets/transit_station_map.dart';
import '../widgets/ad_banner_widget.dart';
import '../widgets/transit_station_name.dart';

enum _MetroPanel { live, map }

class MetroScreen extends StatefulWidget {
  const MetroScreen({
    required this.isActive,
    this.showAdBanner = true,
    this.adMinimumDensity = 1,
    this.repository,
    this.positionResolver,
    super.key,
  });

  final bool isActive;
  final bool showAdBanner;
  final int adMinimumDensity;
  final TransitRepository? repository;
  final Future<Position> Function()? positionResolver;

  @override
  State<MetroScreen> createState() => _MetroScreenState();
}

class _MetroScreenState extends State<MetroScreen> with NetworkRecoveryMixin {
  late final TransitRepository _repo =
      widget.repository ?? TransitRepository.shared;

  bool _loading = true;
  bool _loadingSystem = false;
  bool _loadingEta = false;
  bool _locating = false;
  String? _pageError;
  String? _lineError;
  _MetroPanel _panel = _MetroPanel.live;

  List<MetroSystem> _systems = [];
  List<MetroLine> _lines = [];
  List<MetroStation> _stations = [];
  List<MetroStationOfLine> _stationOfLine = [];
  MetroSystem? _selectedSystem;
  MetroLine? _selectedLine;
  String? _selectedStationId;
  int? _selectedDirection;

  List<MetroLiveBoardEntry> _etaEntries = [];
  String _etaSource = 'unknown';
  String? _etaMessage;
  List<MetroFrequencyInfo>? _frequency;
  Timer? _refreshTimer;
  final _systemsRequest = RequestSequence();
  final _systemDataRequest = RequestSequence();
  final _etaRequest = RequestSequence();
  final _locationRequest = RequestSequence();

  @override
  void initState() {
    super.initState();
    _loadSystems();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MetroScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive == widget.isActive) {
      return;
    }
    if (!widget.isActive) {
      _cancelNearestLookup();
      _refreshTimer?.cancel();
      _refreshTimer = null;
      return;
    }
    if (_selectedLine != null) {
      unawaited(_loadLineEta());
    } else if (!_loading) {
      unawaited(_loadSystems());
    }
  }

  @override
  void onNetworkRestored() {
    if (!widget.isActive) return;
    if (_pageError != null) {
      unawaited(_loadSystems());
    } else if (_selectedLine != null) {
      unawaited(_loadLineEta());
    }
  }

  Future<void> _loadSystems({bool refresh = false}) async {
    _cancelNearestLookup();
    final request = _systemsRequest.next();
    if (refresh) {
      _repo.invalidateCache('metro_');
    }
    setState(() {
      _loading = true;
      _pageError = null;
    });
    try {
      final systems = await _repo.getMetroSystems();
      if (!mounted || !_systemsRequest.isCurrent(request)) {
        return;
      }
      final selectedSystem =
          _pickSystem(systems, _selectedSystem?.system) ??
          (systems.isNotEmpty ? systems.first : null);
      setState(() {
        _systems = systems;
        _selectedSystem = selectedSystem;
      });
      if (selectedSystem != null) {
        await _loadSystemData(system: selectedSystem);
      }
    } catch (error) {
      if (!mounted || !_systemsRequest.isCurrent(request)) {
        return;
      }
      setState(
        () => _pageError = localizedFriendlyError(
          AppLocalizations.of(context),
          error,
        ),
      );
    } finally {
      if (mounted && _systemsRequest.isCurrent(request)) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadSystemData({
    required MetroSystem system,
    bool refresh = false,
  }) async {
    _cancelNearestLookup();
    final request = _systemDataRequest.next();
    _etaRequest.next();
    if (refresh) {
      _repo.invalidateCache('metro_');
    }
    _refreshTimer?.cancel();
    setState(() {
      _loadingSystem = true;
      _lineError = null;
      _selectedSystem = system;
      _etaEntries = const [];
      _etaSource = 'unknown';
      _etaMessage = null;
      _frequency = null;
    });
    try {
      final futures = await Future.wait([
        _repo.getMetroLines(system.system),
        _repo.getMetroStations(system.system),
        _repo.getMetroStationOfLine(system.system),
      ]);
      if (!mounted || !_systemDataRequest.isCurrent(request)) {
        return;
      }

      final lines = futures[0] as List<MetroLine>;
      final stations = futures[1] as List<MetroStation>;
      final stationOfLine = futures[2] as List<MetroStationOfLine>;
      final selectedLine =
          _pickLine(lines, _selectedLine?.lineId) ??
          (lines.isNotEmpty ? lines.first : null);
      final selectedStationId = _firstStationId(
        stationOfLine,
        selectedLine?.lineId,
      );
      final directions = selectedLine == null
          ? const <MetroStationOfLine>[]
          : buildMetroDirections(
              lineId: selectedLine.lineId,
              stationOfLine: stationOfLine,
            );

      setState(() {
        _lines = lines;
        _stations = stations;
        _stationOfLine = stationOfLine;
        _selectedLine = selectedLine;
        _selectedStationId = selectedStationId;
        _selectedDirection = _validDirection(directions, _selectedDirection);
      });
      if (selectedLine != null) {
        await _loadLineEta(line: selectedLine);
      }
    } catch (error) {
      if (!mounted || !_systemDataRequest.isCurrent(request)) {
        return;
      }
      setState(
        () => _pageError = localizedFriendlyError(
          AppLocalizations.of(context),
          error,
        ),
      );
    } finally {
      if (mounted && _systemDataRequest.isCurrent(request)) {
        setState(() => _loadingSystem = false);
      }
    }
  }

  void _cancelNearestLookup() {
    _locationRequest.next();
    if (_locating) {
      setState(() => _locating = false);
    }
  }

  void _showLocationMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _locateNearestStation() async {
    if (_locating || _loading || _loadingSystem || _systems.isEmpty) {
      return;
    }
    final request = _locationRequest.next();
    setState(() => _locating = true);
    try {
      final position = await (widget.positionResolver ?? resolveUserPosition)();
      if (!mounted || !_locationRequest.isCurrent(request)) {
        return;
      }
      // Search every system: the current tab may still show a different city.
      // Keep usable systems when one provider is temporarily unavailable.
      final results = await Future.wait(
        _systems.map((system) async {
          try {
            return await loadMetroSystemData(_repo, system);
          } catch (_) {
            return null;
          }
        }),
      );
      if (!mounted || !_locationRequest.isCurrent(request)) {
        return;
      }
      final l10n = AppLocalizations.of(context);
      final available = results.whereType<MetroSystemData>().toList();
      if (available.isEmpty) {
        _showLocationMessage(l10n.metroStationLookupFailed);
        return;
      }
      final (:nearest, :usableSystems) = nearestMetroStation(
        available,
        latitude: position.latitude,
        longitude: position.longitude,
        preferredSystem: _selectedSystem?.system,
        preferredLineId: _selectedLine?.lineId,
      );
      if (nearest == null) {
        _showLocationMessage(
          available.length < results.length
              ? l10n.metroStationLookupFailed
              : l10n.railPickerNoNearby,
        );
        return;
      }

      _systemDataRequest.next();
      _etaRequest.next();
      _refreshTimer?.cancel();
      setState(() {
        _selectedSystem = nearest.data.system;
        _lines = nearest.data.lines;
        _stations = nearest.data.stations;
        _stationOfLine = nearest.data.stationOfLine;
        _selectedLine = nearest.line;
        _selectedStationId = nearest.station.stationId;
        _selectedDirection = null;
        _etaEntries = const [];
        _etaSource = 'unknown';
        _etaMessage = null;
        _frequency = null;
        _pageError = null;
        _lineError = null;
        _panel = _MetroPanel.map;
      });
      final distance = nearest.distanceMeters < 1000
          ? l10n.distanceMetersValue(nearest.distanceMeters.round())
          : l10n.distanceKilometersValue(
              (nearest.distanceMeters / 1000).toStringAsFixed(1),
            );
      final name = TransitName(
        zh: nearest.station.name,
        en: nearest.station.nameEn,
        stableId: nearest.station.stationId,
      ).forLocale(l10n.localeName);
      final message = l10n.railPickerNearest(name, distance);
      _showLocationMessage(
        usableSystems < results.length
            ? '$message\n${l10n.metroNearbyPartial}'
            : message,
      );
      unawaited(_loadLineEta());
    } on LocationFailure catch (error) {
      if (!mounted || !_locationRequest.isCurrent(request)) {
        return;
      }
      final l10n = AppLocalizations.of(context);
      _showLocationMessage(
        error.serviceDisabled
            ? l10n.locationServicesDisabled
            : error.permissionDenied || error.deniedForever
            ? l10n.locationPermissionDenied
            : l10n.railLocationUnavailable,
      );
    } catch (_) {
      if (mounted && _locationRequest.isCurrent(request)) {
        _showLocationMessage(
          AppLocalizations.of(context).railLocationUnavailable,
        );
      }
    } finally {
      if (mounted && _locationRequest.isCurrent(request)) {
        setState(() => _locating = false);
      }
    }
  }

  Future<void> _loadLineEta({MetroLine? line, bool resetTimer = true}) async {
    final activeSystem = _selectedSystem;
    final activeLine = line ?? _selectedLine;
    if (activeSystem == null || activeLine == null) {
      return;
    }
    final request = _etaRequest.next();
    final directions = buildMetroDirections(
      lineId: activeLine.lineId,
      stationOfLine: _stationOfLine,
    );
    setState(() {
      _loadingEta = true;
      _lineError = null;
      _selectedLine = activeLine;
      _selectedDirection = _validDirection(directions, _selectedDirection);
    });
    try {
      final eta = await _repo.getMetroLineEta(
        activeSystem.system,
        activeLine.lineId,
      );
      if (!mounted || !_etaRequest.isCurrent(request)) {
        return;
      }
      final selectedStationId =
          _lineContainsStation(activeLine.lineId, _selectedStationId)
          ? _selectedStationId
          : _firstStationId(_stationOfLine, activeLine.lineId);
      setState(() {
        _selectedLine = activeLine;
        _selectedStationId = selectedStationId;
        _etaEntries = eta.entries;
        _etaSource = eta.source;
        _etaMessage = eta.message;
        _frequency = eta.frequency;
      });
      if (resetTimer && widget.isActive) {
        _refreshTimer?.cancel();
        _refreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
          if (!mounted || !widget.isActive) {
            _refreshTimer?.cancel();
            _refreshTimer = null;
            return;
          }
          if (appIsInBackground) {
            return;
          }
          unawaited(_loadLineEta(resetTimer: false));
        });
      }
    } catch (error) {
      if (!mounted || !_etaRequest.isCurrent(request)) {
        return;
      }
      setState(
        () => _lineError = localizedFriendlyError(
          AppLocalizations.of(context),
          error,
        ),
      );
    } finally {
      if (mounted && _etaRequest.isCurrent(request)) {
        setState(() => _loadingEta = false);
      }
    }
  }

  MetroSystem? _pickSystem(List<MetroSystem> systems, String? systemCode) {
    if (systemCode == null || systemCode.isEmpty) {
      return null;
    }
    for (final system in systems) {
      if (system.system == systemCode) {
        return system;
      }
    }
    return null;
  }

  MetroLine? _pickLine(List<MetroLine> lines, String? lineId) {
    if (lineId == null || lineId.isEmpty) {
      return null;
    }
    for (final line in lines) {
      if (line.lineId == lineId) {
        return line;
      }
    }
    return null;
  }

  int? _validDirection(
    List<MetroStationOfLine> directions,
    int? preferredDirection,
  ) {
    if (directions.isEmpty) {
      return null;
    }
    if (directions.any(
      (direction) => direction.direction == preferredDirection,
    )) {
      return preferredDirection;
    }
    return directions.first.direction;
  }

  String? _firstStationId(
    List<MetroStationOfLine> stationOfLine,
    String? lineId,
  ) {
    if (lineId == null) {
      return null;
    }
    for (final entry in stationOfLine) {
      if (entry.lineId == lineId && entry.stations.isNotEmpty) {
        return entry.stations.first.stationId;
      }
    }
    return null;
  }

  bool _lineContainsStation(String lineId, String? stationId) {
    if (stationId == null || stationId.isEmpty) {
      return false;
    }
    for (final entry in _lineDirections) {
      for (final station in entry.stations) {
        if (station.stationId == stationId && entry.lineId == lineId) {
          return true;
        }
      }
    }
    return false;
  }

  List<MetroStationOfLine> get _lineDirections {
    final selectedLine = _selectedLine;
    if (selectedLine == null) {
      return const [];
    }
    return buildMetroDirections(
      lineId: selectedLine.lineId,
      stationOfLine: _stationOfLine,
    );
  }

  Map<String, MetroStation> get _stationLookup {
    if (_selectedLine == null) {
      return const {};
    }
    return buildMetroStationLookup(
      stations: _stations,
      lineStations: _uniqueStations,
    );
  }

  List<MetroStationSequence> get _uniqueStations {
    final seen = <String>{};
    final stations = <MetroStationSequence>[];
    for (final direction in _lineDirections) {
      for (final station in direction.stations) {
        if (seen.add(station.stationId)) {
          stations.add(station);
        }
      }
    }
    return stations;
  }

  MetroHeadway? get _currentHeadway {
    final selectedLine = _selectedLine;
    final frequency = _frequency;
    if (selectedLine == null || frequency == null || frequency.isEmpty) {
      return null;
    }
    final matched = frequency
        .where((item) => item.lineId == selectedLine.lineId)
        .toList();
    final pool = matched.isNotEmpty ? matched : frequency;
    final now = TimeOfDay.now();
    final nowMinutes = now.hour * 60 + now.minute;

    for (final info in pool) {
      for (final headway in info.headways) {
        final startParts = headway.startTime.split(':');
        final endParts = headway.endTime.split(':');
        if (startParts.length < 2 || endParts.length < 2) {
          continue;
        }
        final startHour = int.tryParse(startParts[0]);
        final startMinute = int.tryParse(startParts[1]);
        final endHour = int.tryParse(endParts[0]);
        final endMinute = int.tryParse(endParts[1]);
        if (startHour == null ||
            startMinute == null ||
            endHour == null ||
            endMinute == null ||
            startHour < 0 ||
            startHour > 23 ||
            endHour < 0 ||
            endHour > 23 ||
            startMinute < 0 ||
            startMinute > 59 ||
            endMinute < 0 ||
            endMinute > 59) {
          continue;
        }
        final startMinutes = startHour * 60 + startMinute;
        final endMinutes = endHour * 60 + endMinute;
        if (nowMinutes >= startMinutes && nowMinutes <= endMinutes) {
          return headway;
        }
      }
    }

    for (final info in pool) {
      if (info.headways.isNotEmpty) {
        return info.headways.first;
      }
    }
    return null;
  }

  List<MetroLiveBoardEntry> _entriesForStation(String stationId) {
    final selectedLine = _selectedLine;
    if (selectedLine == null) {
      return const [];
    }
    final entries = _etaEntries
        .where(
          (entry) =>
              entry.lineId == selectedLine.lineId &&
              entry.stationId == stationId,
        )
        .toList(growable: false);
    entries.sort(_compareEntries);
    return entries;
  }

  int _compareEntries(MetroLiveBoardEntry left, MetroLiveBoardEntry right) {
    final leftEta = left.estimatedTime ?? 1 << 30;
    final rightEta = right.estimatedTime ?? 1 << 30;
    return leftEta.compareTo(rightEta);
  }

  MetroLiveBoardEntry? _nearestEntry(
    MetroStationOfLine direction,
    MetroStationSequence station,
  ) {
    final matches = [
      for (final entry in _etaEntries)
        if (entry.stationId == station.stationId &&
            metroEntryRunsTowards(entry, direction))
          entry,
    ]..sort(_compareEntries);
    return matches.firstOrNull;
  }

  Color _parseLineColor(String hex) {
    if (hex.isEmpty) {
      return Colors.grey;
    }
    final cleaned = hex.replaceAll('#', '');
    if (cleaned.length == 6) {
      final value = int.tryParse('FF$cleaned', radix: 16);
      if (value != null) {
        return Color(value);
      }
    }
    return Colors.grey;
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
        title: Text(l10n.transitMetro),
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            key: const ValueKey('metro_locate_nearest'),
            tooltip: l10n.metroLocateNearest,
            onPressed:
                _loading || _loadingSystem || _locating || _systems.isEmpty
                ? null
                : _locateNearestStation,
            icon: _locating
                ? SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: l10n.metroLocating,
                    ),
                  )
                : const Icon(Icons.my_location_rounded),
          ),
          IconButton(
            tooltip: l10n.commonRefresh,
            onPressed: _selectedSystem == null
                ? () => _loadSystems(refresh: true)
                : () =>
                      _loadSystemData(system: _selectedSystem!, refresh: true),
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
                    _systems.isEmpty,
                    _systems.isEmpty && _loading,
                    _systems.isEmpty && _pageError != null,
                  ),
                  child: _loading && _systems.isEmpty
                      ? const AppLoadingList()
                      : _pageError != null && _systems.isEmpty
                      ? TransitErrorState(
                          message: _pageError!,
                          onRetry: () => _loadSystems(refresh: true),
                        )
                      : RefreshIndicator(
                          onRefresh: _selectedSystem == null
                              ? () => _loadSystems(refresh: true)
                              : () => _loadSystemData(
                                  system: _selectedSystem!,
                                  refresh: true,
                                ),
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            children: [
                              _buildSystemSelector(theme),
                              const SizedBox(height: 8),
                              _buildLineSelector(theme),
                              // Always reserved, so loading never moves the page.
                              SizedBox(
                                height: 16,
                                child: _loadingSystem || _loadingEta
                                    ? const Center(
                                        child: LinearProgressIndicator(
                                          minHeight: 2,
                                        ),
                                      )
                                    : null,
                              ),
                              if (_lineError != null) ...[
                                Text(
                                  _lineError!,
                                  style: TextStyle(
                                    color: theme.colorScheme.error,
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              _MetroPanelButtons(
                                current: _panel,
                                onChanged: (panel) {
                                  _cancelNearestLookup();
                                  setState(() => _panel = panel);
                                },
                              ),
                              const SizedBox(height: 12),
                              AppContentTransition(
                                state: _panel,
                                child: switch (_panel) {
                                  _MetroPanel.live => _buildLivePanel(theme),
                                  _MetroPanel.map => _buildMapPanel(theme),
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

  Widget _buildSystemSelector(ThemeData theme) {
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          // Scrolls out to the screen edges, not to the page padding.
          clipBehavior: Clip.none,
          child: Row(
            children: [
              for (final (index, system) in _systems.indexed) ...[
                if (index > 0) const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(system.name),
                  selected: system.system == _selectedSystem?.system,
                  showCheckmark: false,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  // Four systems fit side by side on a large iPhone.
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 8,
                  ),
                  // Also covers the disabled state while a system loads.
                  color: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? colors.primaryContainer
                        : colors.surfaceContainerHighest.withValues(alpha: 0.6),
                  ),
                  labelStyle: theme.textTheme.labelLarge?.copyWith(
                    color: system.system == _selectedSystem?.system
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: _loadingSystem
                      ? null
                      : (_) => _loadSystemData(system: system),
                ),
              ],
            ],
          ),
        ),
        if (_selectedSystem == null)
          Text(
            AppLocalizations.of(context).metroChooseSystem,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _buildLineSelector(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    if (_lines.isEmpty) {
      return TransitEmptyPanel(
        icon: Icons.directions_transit_rounded,
        label: l10n.metroNoLines,
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _lines
          .map((line) {
            final selected = line.lineId == _selectedLine?.lineId;
            return _LinePill(
              line: line,
              selected: selected,
              onTap: _loadingSystem
                  ? null
                  : () {
                      _cancelNearestLookup();
                      unawaited(_loadLineEta(line: line));
                    },
            );
          })
          .toList(growable: false),
    );
  }

  /// A caption for times that are not live; null when there is nothing to say.
  Widget? _buildSourceBanner(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final currentHeadway = _currentHeadway;
    final message = switch (_etaSource) {
      'liveboard' => _etaMessage,
      'timetable' => _etaMessage ?? l10n.metroTimetableEstimate,
      'frequency' =>
        currentHeadway == null
            ? (_etaMessage ?? l10n.metroFrequencyOnly)
            : l10n.metroFrequencyEstimate(
                currentHeadway.minHeadway,
                currentHeadway.maxHeadway,
              ),
      _ => _etaMessage ?? (_etaEntries.isEmpty ? null : l10n.metroEtaUnknown),
    };
    if (message == null || message.isEmpty) {
      return null;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            _etaSource == 'liveboard'
                ? Icons.wifi_tethering_rounded
                : Icons.schedule_rounded,
            size: MediaQuery.textScalerOf(context).scale(14),
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLivePanel(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    if (_selectedLine == null) {
      return TransitEmptyPanel(
        key: const ValueKey('metro_live_empty'),
        icon: Icons.subway_rounded,
        label: l10n.metroChooseLine,
      );
    }
    if (_lineDirections.isEmpty) {
      return TransitEmptyPanel(
        key: const ValueKey('metro_live_no_stations'),
        icon: Icons.timeline_rounded,
        label: l10n.metroNoStationSequence,
      );
    }

    final directions = _lineDirections;
    final selectedDirection = _validDirection(directions, _selectedDirection);
    final direction = directions.firstWhere(
      (item) => item.direction == selectedDirection,
      orElse: () => directions.first,
    );

    // A frequency line states its headway once, in the caption.
    final headway = _currentHeadway;
    final isFrequency = _etaSource == 'frequency';
    final caption = _buildSourceBanner(theme);

    return Column(
      key: const ValueKey('metro_live'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (directions.length > 1) ...[
          MetroDirectionSelector(
            directions: directions,
            selectedDirection: direction.direction,
            onChanged: (value) {
              _cancelNearestLookup();
              setState(() => _selectedDirection = value);
            },
          ),
          const SizedBox(height: 12),
        ],
        if (caption != null) ...[caption, const SizedBox(height: 12)],
        AppContentTransition(
          state: direction.direction,
          child: _DirectionSection(
            key: ValueKey('metro_direction_${direction.direction}'),
            direction: direction,
            lineColor: _parseLineColor(_selectedLine!.color),
            onStationTap: (stationId) {
              _cancelNearestLookup();
              setState(() {
                _selectedStationId = stationId;
                _panel = _MetroPanel.map;
              });
            },
            stationBuilder: (station) {
              final entry = _nearestEntry(direction, station);
              final terminalId = direction.stations.last.stationId;
              // Nothing leaves the last stop in this direction.
              final isTerminal = station.stationId == terminalId;
              return _MetroStationRow(
                station: station,
                entry: entry,
                turnsBackEarly: entry?.destinationId != terminalId,
                showBadge:
                    entry != null ||
                    !isTerminal && (!isFrequency || headway == null),
                frequencyLabel: headway == null || isFrequency
                    ? null
                    : l10n.metroHeadway(headway.minHeadway, headway.maxHeadway),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMapPanel(ThemeData theme) {
    final l10n = AppLocalizations.of(context);
    final selectedLine = _selectedLine;
    final lineColor = _parseLineColor(selectedLine?.color ?? '');
    final points = _uniqueStations
        .map((sequence) {
          final station = _stationLookup[sequence.stationId];
          return TransitMapPoint(
            id: sequence.stationId,
            label: sequence.name,
            subtitle: sequence.nameEn,
            name: TransitName(
              zh: sequence.name,
              en: sequence.nameEn,
              stableId: sequence.stationId,
            ),
            latitude: station?.lat ?? 0,
            longitude: station?.lon ?? 0,
            color: lineColor,
          );
        })
        .toList(growable: false);

    final data = _selectedStationCardData;
    // Without arrivals the station card already says it is a headway estimate.
    final caption = data != null && data.$2.isEmpty && _currentHeadway != null
        ? null
        : _buildSourceBanner(theme);

    return Column(
      key: const ValueKey('metro_map'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.metroMapHint,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: TransitStationMap(
            points: points,
            selectedPointId: _selectedStationId,
            onPointSelected: (point) {
              _cancelNearestLookup();
              setState(() => _selectedStationId = point.id);
            },
            height: 360,
            emptyLabel: l10n.metroNoCoordinates,
          ),
        ),
        const SizedBox(height: 12),
        if (caption != null) ...[caption, const SizedBox(height: 12)],
        if (data != null)
          _SelectedMetroStationCard(
            name: TransitName(
              zh: data.$1.name,
              en: data.$1.nameEn,
              stableId: data.$1.stationId,
            ),
            entries: data.$2,
            headway: _currentHeadway,
          ),
      ],
    );
  }

  (MetroStationSequence, List<MetroLiveBoardEntry>)?
  get _selectedStationCardData {
    final stationId = _selectedStationId;
    if (stationId == null) {
      return null;
    }
    for (final station in _uniqueStations) {
      if (station.stationId == stationId) {
        return (station, _entriesForStation(stationId));
      }
    }
    return null;
  }
}

/// Some line colours nearly vanish on the dark themes; lighten just enough.
Color _visibleLineColor(Color color, ColorScheme colors) {
  if (colors.brightness != Brightness.dark) {
    return color;
  }
  final floor = 3 * (colors.surface.computeLuminance() + 0.05) - 0.05;
  var visible = color;
  for (var step = 1; step <= 10 && visible.computeLuminance() < floor; step++) {
    visible = Color.lerp(color, Colors.white, step / 20)!;
  }
  return visible;
}

class _MetroPanelButtons extends StatelessWidget {
  const _MetroPanelButtons({required this.current, required this.onChanged});

  final _MetroPanel current;
  final ValueChanged<_MetroPanel> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return TransitSegmentedControl<_MetroPanel>(
      segments: [
        TransitSegment(
          value: _MetroPanel.live,
          icon: Icons.access_time_filled_rounded,
          label: l10n.metroLiveArrivals,
        ),
        TransitSegment(
          value: _MetroPanel.map,
          icon: Icons.map_rounded,
          label: l10n.metroStationMap,
        ),
      ],
      selected: current,
      onChanged: onChanged,
    );
  }
}

class _LinePill extends StatelessWidget {
  const _LinePill({
    required this.line,
    required this.selected,
    required this.onTap,
  });

  final MetroLine line;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final lineColor = _parseLineColor(line.color);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // Black or white, whichever contrasts more with the line colour.
    final onLineColor = lineColor.computeLuminance() > 0.179
        ? Colors.black
        : Colors.white;
    final radius = BorderRadius.circular(14);

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? lineColor
            : colors.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!selected) ...[
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _visibleLineColor(lineColor, colors),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      line.name,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: selected ? onLineColor : colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _parseLineColor(String hex) {
    final cleaned = hex.replaceAll('#', '');
    if (cleaned.length == 6) {
      final value = int.tryParse('FF$cleaned', radix: 16);
      if (value != null) {
        return Color(value);
      }
    }
    return Colors.grey;
  }
}

class MetroDirectionSelector extends StatelessWidget {
  const MetroDirectionSelector({
    required this.directions,
    required this.selectedDirection,
    required this.onChanged,
    super.key,
  });

  final List<MetroStationOfLine> directions;
  final int selectedDirection;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return TransitSegmentedControl<int>(
      key: const ValueKey('metro_direction_selector'),
      segments: [
        for (final direction in directions)
          TransitSegment(
            key: ValueKey('metro_direction_button_${direction.direction}'),
            value: direction.direction,
            label: direction.stations.isEmpty
                ? l10n.directionNumber(direction.direction + 1)
                : l10n.metroDirectionHeading(direction.stations.last.name),
          ),
      ],
      selected: selectedDirection,
      onChanged: onChanged,
    );
  }
}

class _DirectionSection extends StatelessWidget {
  const _DirectionSection({
    required this.direction,
    required this.lineColor,
    required this.stationBuilder,
    required this.onStationTap,
    super.key,
  });

  final MetroStationOfLine direction;
  final Color lineColor;
  final Widget Function(MetroStationSequence station) stationBuilder;
  final ValueChanged<String> onStationTap;

  @override
  Widget build(BuildContext context) {
    final color = _visibleLineColor(lineColor, Theme.of(context).colorScheme);
    final stations = direction.stations;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, station) in stations.indexed)
              InkWell(
                onTap: () => onStationTap(station.stationId),
                child: CustomPaint(
                  painter: _LineStopPainter(
                    color: color,
                    isFirst: index == 0,
                    isLast: index == stations.length - 1,
                  ),
                  child: stationBuilder(station),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One stop of the line diagram: a ring on the line, which starts at the first
/// stop and ends at the last.
class _LineStopPainter extends CustomPainter {
  const _LineStopPainter({
    required this.color,
    required this.isFirst,
    required this.isLast,
  });

  static const _centerX = 24.0;
  static const _radius = 7.0;

  final Color color;
  final bool isFirst;
  final bool isLast;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(_centerX, size.height / 2);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 4;
    if (!isFirst) {
      canvas.drawLine(
        const Offset(_centerX, 0),
        center.translate(0, -_radius),
        paint,
      );
    }
    if (!isLast) {
      canvas.drawLine(
        center.translate(0, _radius),
        Offset(_centerX, size.height),
        paint,
      );
    }
    canvas.drawCircle(
      center,
      _radius,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_LineStopPainter oldDelegate) =>
      color != oldDelegate.color ||
      isFirst != oldDelegate.isFirst ||
      isLast != oldDelegate.isLast;
}

class _MetroStationRow extends StatelessWidget {
  const _MetroStationRow({
    required this.station,
    required this.entry,
    required this.turnsBackEarly,
    required this.showBadge,
    required this.frequencyLabel,
  });

  final MetroStationSequence station;
  final MetroLiveBoardEntry? entry;

  /// The other trains only repeat the direction chosen above the list.
  final bool turnsBackEarly;
  final bool showBadge;
  final String? frequencyLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(48, 6, 12, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TransitStationName(
                    name: TransitName(
                      zh: station.name,
                      en: station.nameEn,
                      stableId: station.stationId,
                    ),
                    primaryMaxLines: 2,
                    primaryStyle: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    secondaryStyle: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (turnsBackEarly && entry != null)
                    Text(
                      entry!.tripHeadSign,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (showBadge) ...[
              const SizedBox(width: 12),
              GenericEtaBadge(
                seconds: entry?.estimatedTime,
                message: entry == null ? frequencyLabel : null,
                size: _metroBadgeSize(context),
                darkBackground: true,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

double _metroBadgeSize(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(40).clamp(48.0, 64.0);

class _SelectedMetroStationCard extends StatelessWidget {
  const _SelectedMetroStationCard({
    required this.name,
    required this.entries,
    required this.headway,
  });

  final TransitName name;
  final List<MetroLiveBoardEntry> entries;
  final MetroHeadway? headway;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return TransitListCard(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: TransitStationName(
            name: name,
            primaryMaxLines: 2,
            primaryStyle: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(
              headway == null
                  ? l10n.metroNoLiveArrivals
                  : l10n.metroFrequencyOnlyEstimate(
                      headway!.minHeadway,
                      headway!.maxHeadway,
                    ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final entry in entries.take(4)) _MetroArrivalTile(entry: entry),
      ],
    );
  }
}

class _MetroArrivalTile extends StatelessWidget {
  const _MetroArrivalTile({required this.entry});

  final MetroLiveBoardEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final headSign = entry.tripHeadSign;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headSign.isEmpty
                      ? l10n.metroDestination(entry.destinationName)
                      : headSign,
                  style: theme.textTheme.titleMedium,
                ),
                // Most head signs already name the destination.
                if (headSign.isNotEmpty &&
                    !headSign.contains(entry.destinationName))
                  Text(
                    l10n.metroDestination(entry.destinationName),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          GenericEtaBadge(
            seconds: entry.estimatedTime,
            size: _metroBadgeSize(context),
            darkBackground: true,
          ),
        ],
      ),
    );
  }
}
