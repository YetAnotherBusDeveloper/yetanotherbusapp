import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum LiveActivityUpdate { updated, ended, superseded, unavailable }

class LiveActivityDisplayState {
  const LiveActivityDisplayState({
    required this.stopId,
    required this.stopName,
    this.alertStopName,
    this.previousStopName,
    this.nextStopName,
    this.lineStopNames,
    this.lineCurrentStopIndex,
    this.lineHighlightedStopIndex,
    this.modeLabel,
    this.statusText,
    this.etaSeconds,
    this.etaMessage,
    this.vehicleId,
    this.vehiclePinned = false,
    this.progressValue,
    this.progressTotal,
    this.boardingPromptId,
    this.alertKind,
  });

  final int stopId;
  final String stopName;
  final String? alertStopName;
  final String? previousStopName;
  final String? nextStopName;
  final List<String>? lineStopNames;
  final int? lineCurrentStopIndex;
  final int? lineHighlightedStopIndex;
  final String? modeLabel;
  final String? statusText;
  final int? etaSeconds;
  final String? etaMessage;
  final String? vehicleId;

  /// Whether [vehicleId] is a bus the rider pinned.
  final bool vehiclePinned;
  final int? progressValue;
  final int? progressTotal;
  final String? boardingPromptId;
  final String? alertKind;

  Map<String, Object?> toArguments() {
    return <String, Object?>{
      'displayStopId': stopId,
      'displayStopName': stopName,
      'alertStopName': alertStopName,
      'previousStopName': previousStopName,
      'nextStopName': nextStopName,
      'lineStopNames': lineStopNames,
      'lineCurrentStopIndex': lineCurrentStopIndex,
      'lineHighlightedStopIndex': lineHighlightedStopIndex,
      'modeLabel': modeLabel,
      'statusText': statusText,
      'etaSeconds': etaSeconds,
      'etaMessage': etaMessage,
      'vehicleId': vehicleId,
      'vehiclePinned': vehiclePinned,
      'progressValue': progressValue,
      'progressTotal': progressTotal,
      'boardingPromptActive': boardingPromptId != null,
      'boardingPromptId': boardingPromptId,
      'alertKind': alertKind,
    }..removeWhere((_, value) => value == null);
  }
}

/// The route a Live Activity was started for.
@immutable
class LiveActivityRoute {
  const LiveActivityRoute({
    required this.routeName,
    required this.pathName,
    required this.routeKey,
    required this.provider,
    required this.pathId,
  });

  final String routeName;
  final String pathName;
  final int routeKey;
  final String provider;
  final int pathId;
}

/// One instance per destination and activity owner. Building a display state
/// is not delivery: starts, failed updates and superseded requests don't count.
class LiveActivityDestinationAlerts {
  static const _arriving = 'destination_arriving';
  static const _imminent = 'destination_imminent';
  final _issued = <String>{};
  Timer? _alertHold;
  ({String owner, VoidCallback end})? _pendingEnd;
  bool _disposed = false;

  String? next({
    required bool foreground,
    required int remainingStops,
    required double? destinationDistanceMeters,
  }) {
    if (_disposed || foreground || _issued.contains(_arriving)) return null;
    if (_pendingEnd != null ||
        remainingStops <= 1 ||
        (destinationDistanceMeters != null &&
            destinationDistanceMeters <= 120)) {
      return _arriving;
    }
    return remainingStops <= 2 && !_issued.contains(_imminent)
        ? _imminent
        : null;
  }

  /// Retain a qualified arrival, even if the rider walks to a different stop
  /// or the location stream goes quiet before the alert hold expires.
  void requestAutoClear({
    required String? ownerActivityId,
    required bool foreground,
    required VoidCallback end,
  }) {
    if (_disposed ||
        ownerActivityId == null ||
        !LiveActivityService.ownsActivity(ownerActivityId)) {
      return;
    }
    _pendingEnd ??= (owner: ownerActivityId, end: end);
    if (foreground) onResume();
    if (_alertHold?.isActive == false) _finish();
  }

  void onResume() {
    if (!_issued.contains(_arriving)) _finish();
  }

  void cancelPendingEnd() {
    _pendingEnd = null;
  }

  void _finish() {
    final pending = _pendingEnd;
    _pendingEnd = null;
    if (!_disposed &&
        pending != null &&
        LiveActivityService.ownsActivity(pending.owner)) {
      pending.end();
    }
  }

  void dispose() {
    _disposed = true;
    _pendingEnd = null;
    _alertHold?.cancel();
  }

  Future<LiveActivityUpdate> publish(
    LiveActivityDisplayState state, {
    required String? ownerActivityId,
  }) async {
    if (_disposed || ownerActivityId == null) {
      return LiveActivityUpdate.superseded;
    }
    final kind = state.alertKind;
    if (kind != null && (kind == _arriving || kind == _imminent)) {
      _issued.add(kind);
    }
    final result = await LiveActivityService.updateLiveActivity(
      state,
      ownerActivityId: ownerActivityId,
    );
    if (_disposed) return LiveActivityUpdate.superseded;
    if (result != LiveActivityUpdate.updated) {
      _issued.remove(kind);
    } else if (kind == _arriving) {
      _alertHold = Timer(const Duration(seconds: 10), _finish);
    }
    return result;
  }
}

class LiveActivityService {
  LiveActivityService._();

  static const _channel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/live_activity',
  );

  static bool get _isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static String? _activeActivityId;
  static LiveActivityRoute? _activeRoute;
  static int _nextStart = 0;
  static int _lastCompletedStart = 0;
  static void Function(bool boarded, String promptId)? _boardingActionHandler;
  static bool _methodCallHandlerInstalled = false;

  static void _dispatchBoardingAction(Object? args) {
    if (args case {'boarded': bool boarded, 'promptId': String promptId}) {
      if (promptId.isNotEmpty) _boardingActionHandler?.call(boarded, promptId);
    }
  }

  static Future<void> setBoardingActionHandler(
    void Function(bool boarded, String promptId)? handler,
  ) async {
    _boardingActionHandler = handler;
    if (!_isIOS) return;

    if (!_methodCallHandlerInstalled) {
      _methodCallHandlerInstalled = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onBoardingAction') {
          _dispatchBoardingAction(call.arguments);
        }
      });
    }

    if (handler == null) return;
    try {
      await _channel.invokeMethod<void>('setBoardingActionListenerReady');
      final pending = await _channel.invokeMethod<Object>(
        'takePendingBoardingAction',
      );
      if (pending != null && identical(_boardingActionHandler, handler)) {
        _dispatchBoardingAction(pending);
      }
    } on PlatformException {
      // Ignore.
    } on MissingPluginException {
      // Ignore.
    }
  }

  static bool get isActive => _activeActivityId != null;

  /// The route the active Live Activity shows; null when none is active.
  static LiveActivityRoute? get activeRoute =>
      _activeActivityId == null ? null : _activeRoute;

  /// The identifier of the most recently started Live Activity, if any.
  ///
  /// Use [startOwnedLiveActivity] to obtain the ID of a particular request.
  /// This value can change between its completion and the caller resuming.
  static String? get activeActivityId => _activeActivityId;

  /// Whether [activityId] still identifies the currently active activity.
  static bool ownsActivity(String? activityId) {
    return activityId != null && activityId == _activeActivityId;
  }

  static Future<bool> startLiveActivity({
    required String routeName,
    required String pathName,
    required int routeKey,
    required String provider,
    required int pathId,
    required LiveActivityDisplayState state,
  }) async =>
      await startOwnedLiveActivity(
        routeName: routeName,
        pathName: pathName,
        routeKey: routeKey,
        provider: provider,
        pathId: pathId,
        state: state,
      ) !=
      null;

  /// Returns the ID created by this request, not a later route's activity.
  static Future<String?> startOwnedLiveActivity({
    required String routeName,
    required String pathName,
    required int routeKey,
    required String provider,
    required int pathId,
    required LiveActivityDisplayState state,
  }) async {
    if (!_isIOS) return null;

    final request = ++_nextStart;
    String? id;
    try {
      final arguments = <String, Object?>{
        'routeName': routeName,
        'pathName': pathName,
        'routeKey': routeKey,
        'provider': provider,
        'pathId': pathId,
        ...state.toArguments(),
      };
      id = await _channel.invokeMethod<String>('startLiveActivity', arguments);
    } on PlatformException {
      // Live Activities can be disabled or unavailable.
    } on MissingPluginException {
      // The bridge is not registered yet.
    }
    // A late success or failure must not replace a newer owner. A global
    // stop also invalidates all requests sent before it.
    if (request < _lastCompletedStart) return null;
    _lastCompletedStart = request;
    _activeActivityId = id == null || id.isEmpty ? null : id;
    _activeRoute = _activeActivityId == null
        ? null
        : LiveActivityRoute(
            routeName: routeName,
            pathName: pathName,
            routeKey: routeKey,
            provider: provider,
            pathId: pathId,
          );
    return _activeActivityId;
  }

  /// Updates the active Live Activity.
  ///
  /// When [ownerActivityId] is provided, the update is skipped unless it
  /// matches the currently active activity. Only [LiveActivityUpdate.ended]
  /// should suppress recreation on the next poll.
  static Future<LiveActivityUpdate> updateLiveActivity(
    LiveActivityDisplayState state, {
    String? ownerActivityId,
  }) async {
    final activityId = _activeActivityId;
    final generation = _lastCompletedStart;
    if (!_isIOS || activityId == null) {
      return LiveActivityUpdate.superseded;
    }
    if (ownerActivityId != null && ownerActivityId != activityId) {
      // Another caller owns the current activity; do not overwrite it with
      // data belonging to a different route/bus.
      return LiveActivityUpdate.superseded;
    }

    try {
      final updated = await _channel.invokeMethod<bool>(
        'updateLiveActivity',
        state.toArguments()..['ownerActivityId'] = activityId,
      );
      // A replacement can finish starting while this update waits in iOS's
      // queue. Its failure belongs to the original activity, not the new one.
      if (!ownsActivity(activityId) || generation != _nextStart) {
        // A replacement ends the previous activity before requesting its
        // own. A failed or pending start is not a dismissal of the old one.
        return LiveActivityUpdate.superseded;
      }
      if (updated == false) {
        // The native side no longer has this activity (dismissed/ended).
        _activeActivityId = null;
        return LiveActivityUpdate.ended;
      }
      return updated == true
          ? LiveActivityUpdate.updated
          : LiveActivityUpdate.unavailable;
    } on PlatformException {
      return LiveActivityUpdate.unavailable;
    } on MissingPluginException {
      return LiveActivityUpdate.unavailable;
    }
  }

  /// Ends the active Live Activity.
  ///
  /// When [ownerActivityId] is provided, the activity is only ended if it
  /// matches the currently active one, so a disposed screen cannot tear down
  /// an activity started later by another screen.
  static Future<void> endLiveActivity({String? ownerActivityId}) async {
    if (!_isIOS) {
      return;
    }
    if (ownerActivityId != null && ownerActivityId != _activeActivityId) {
      return;
    }

    if (ownerActivityId == null) _lastCompletedStart = ++_nextStart;
    _activeActivityId = null;
    try {
      // Only a global stop (turning off monitoring) may end all activities.
      await _channel.invokeMethod<void>(
        'endLiveActivity',
        ownerActivityId == null ? null : {'ownerActivityId': ownerActivityId},
      );
    } on PlatformException {
      // Ignore.
    } on MissingPluginException {
      // Ignore.
    }
  }

  static Future<bool> isLiveActivityActive() async {
    if (!_isIOS) {
      return false;
    }

    try {
      final result =
          await _channel.invokeMethod<bool>('isLiveActivityActive') ?? false;
      return result;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
