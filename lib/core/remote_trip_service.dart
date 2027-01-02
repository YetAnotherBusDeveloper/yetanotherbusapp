import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'active_trip.dart';
import 'android_trip_monitor.dart';
import 'api_config.dart';
import 'api_http.dart';
import 'api_user_agent.dart';
import 'app_routes.dart';
import 'auth_token_store.dart';
import 'models.dart';
import 'network_client.dart';

/// Push message types sent by BusAPI for account features
/// (see busapiserver `DISCORD_BOT.md`).
const remoteTripRequestPushType = 'trip_request';
const arrivalReminderPushType = 'arrival_reminder';

/// A route sent to this device from the account (e.g. by an AI assistant the
/// rider connected): tapping it opens the route for viewing only.
const routeSharePushType = 'route_share';

const _pushTypes = {
  remoteTripRequestPushType,
  arrivalReminderPushType,
  routeSharePushType,
};
final _pushIdPattern = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');

bool pushExpired(Map<String, dynamic> data, {DateTime? now}) {
  final raw = data['expires_at'];
  if (raw == null) return false; // Notifications from pre-migration servers.
  final deadline = int.tryParse('$raw');
  return deadline == null ||
      deadline <= (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
}

/// What a tapped (or foreground) account push asks the app to do.
@immutable
class RemotePushAction {
  const RemotePushAction({
    required this.type,
    required this.location,
    this.requestId,
    this.shareId,
    this.expiresAt,
  });

  /// [remoteTripRequestPushType], [arrivalReminderPushType] or
  /// [routeSharePushType].
  final String type;

  /// In-app location (path + query), e.g. `/route/tpe/123?routeId=...`.
  /// For a trip request it is only what the push said: the trip that is
  /// started comes from BusAPI when the request is verified
  /// ([VerifiedRemoteTrip]), never from this.
  final String location;

  /// Trip request ID for [remoteTripRequestPushType].
  final String? requestId;

  /// Route share ID for [routeSharePushType].
  final String? shareId;
  final String? expiresAt;

  bool get isTripRequest => type == remoteTripRequestPushType;
  bool get isRouteShare => type == routeSharePushType;

  /// Parses FCM `data`. Returns null for other message types (for example
  /// announcements) or malformed payloads.
  static RemotePushAction? fromData(Map<String, dynamic> data) {
    if (pushExpired(data)) return null;
    final type = '${data['type'] ?? ''}'.trim();
    if (!_pushTypes.contains(type)) {
      return null;
    }
    final location = appLocationFromLink('${data['link'] ?? ''}');
    if (location == null) {
      return null;
    }
    final requestId = '${data['request_id'] ?? ''}'.trim();
    if (type == remoteTripRequestPushType &&
        !_pushIdPattern.hasMatch(requestId)) {
      return null;
    }
    final shareId = '${data['share_id'] ?? ''}'.trim();
    if (type == routeSharePushType && !_pushIdPattern.hasMatch(shareId)) {
      return null;
    }
    return RemotePushAction(
      type: type,
      location: location,
      requestId: type == remoteTripRequestPushType ? requestId : null,
      shareId: type == routeSharePushType ? shareId : null,
      expiresAt: data['expires_at']?.toString(),
    );
  }

  Map<String, String> toPayload() => <String, String>{
    'type': type,
    'link': location,
    'request_id': ?requestId,
    'share_id': ?shareId,
    'expires_at': ?expiresAt,
  };
}

/// Turns an absolute app link (`https://busapp.../route/...`) or a path into
/// an in-app location. Only `/route/` links are accepted, so a push can never
/// navigate somewhere unexpected.
String? appLocationFromLink(String link) {
  final trimmed = link.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.path.startsWith('/route/') ||
      ((uri.hasAuthority || uri.hasScheme) &&
          (uri.scheme != 'https' ||
              !AppRoutes.isSupportedInternalHost(uri.host) ||
              uri.userInfo.isNotEmpty ||
              uri.port != 443))) {
    return null;
  }
  return uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
}

/// A remote trip request waiting on this device (from Discord or elsewhere).
@immutable
class RemoteTripRequest {
  const RemoteTripRequest({
    required this.requestId,
    required this.routeName,
    required this.boardStopName,
    required this.destStopName,
    required this.location,
    required this.source,
  });

  final String requestId;
  final String routeName;
  final String boardStopName;
  final String destStopName;
  final String location;
  final String source;

  static RemoteTripRequest? fromJson(Map<String, dynamic> json) {
    if (pushExpired(json)) return null;
    final requestId = '${json['request_id'] ?? ''}'.trim();
    final status = '${json['status'] ?? ''}'.trim();
    final location = appLocationFromLink('${json['app_link'] ?? ''}');
    if (requestId.isEmpty || location == null) {
      return null;
    }
    if (!_openTripRequestStatuses.contains(status)) {
      return null;
    }
    String name(Object? stop) =>
        stop is Map ? '${stop['name'] ?? stop['stopid'] ?? ''}' : '';
    return RemoteTripRequest(
      requestId: requestId,
      routeName: '${json['route_name'] ?? json['routeid'] ?? ''}',
      boardStopName: name(json['board_stop']),
      destStopName: name(json['dest_stop']),
      location: location,
      source: '${json['source'] ?? ''}',
    );
  }
}

const _openTripRequestStatuses = {'pending', 'delivered', 'opened'};

/// A remote trip request BusAPI confirmed, just now, is still open and was
/// sent to this device of the signed-in account. Only this can start a trip:
/// the route and both stops are BusAPI's, from the confirmation, not from the
/// push or a link.
@immutable
class VerifiedRemoteTrip {
  const VerifiedRemoteTrip({
    required this.requestId,
    required this.location,
    required this.provider,
    required this.routeKey,
    required this.pathId,
    required this.boardStopId,
    required this.destStopId,
    required this.routeName,
    required this.boardStopName,
    required this.destStopName,
    this.routeId,
    this.pathName,
  });

  final String requestId;

  /// The route screen for the trip, from BusAPI's `app_link`.
  final String location;
  final BusProvider provider;
  final int routeKey;
  final String? routeId;
  final int pathId;
  final int boardStopId;
  final int destStopId;
  final String routeName;
  final String? pathName;
  final String boardStopName;
  final String destStopName;

  /// From BusAPI's answer to marking [requestId] opened; null unless it is
  /// that request, still open, for a route direction with both stops.
  static VerifiedRemoteTrip? fromServer(
    Map<String, dynamic> json, {
    required String requestId,
  }) {
    if (pushExpired(json) ||
        '${json['request_id'] ?? ''}'.trim() != requestId ||
        !_openTripRequestStatuses.contains('${json['status'] ?? ''}'.trim())) {
      return null;
    }
    final location = appLocationFromLink('${json['app_link'] ?? ''}');
    if (location == null) {
      return null;
    }
    final intent = parseAppRoute(location);
    final provider = intent.provider;
    final routeKey = intent.routeKey;
    final pathId = intent.pathId;
    final boardStopId = intent.stopId;
    final destStopId = intent.destinationStopId;
    if (intent.kind != AppRouteKind.routeDetail ||
        provider == null ||
        routeKey == null ||
        pathId == null ||
        boardStopId == null ||
        destStopId == null) {
      return null;
    }
    String text(Object? value, [String fallback = '']) {
      final trimmed = '${value ?? ''}'.trim();
      return trimmed.isEmpty ? fallback : trimmed;
    }

    String stopName(Object? stop, int stopId) => stop is Map
        ? text(stop['name'], text(stop['stopid'], '$stopId'))
        : '$stopId';
    final routeName = text(json['route_name'], text(json['routeid']));
    final pathName = text(json['path_name']);
    return VerifiedRemoteTrip(
      requestId: requestId,
      location: location,
      provider: provider,
      routeKey: routeKey,
      routeId: intent.routeId,
      pathId: pathId,
      boardStopId: boardStopId,
      destStopId: destStopId,
      routeName: routeName.isEmpty ? '$routeKey' : routeName,
      pathName: pathName.isEmpty ? null : pathName,
      boardStopName: stopName(json['board_stop'], boardStopId),
      destStopName: stopName(json['dest_stop'], destStopId),
    );
  }

  /// Whether [active] is already this trip: the route, direction and stops.
  bool isTrackedBy(ActiveTripInfo active) =>
      !active.awaitingDestination &&
      active.providerName == provider.name &&
      active.routeKey == routeKey &&
      active.pathId == pathId &&
      active.boardingStopId == boardStopId &&
      active.destinationStopId == destStopId;
}

/// A verified request the rider chose to start, for the route screen.
@immutable
class RemoteTripLaunch {
  const RemoteTripLaunch({required this.trip, this.replaceTripKey});

  final VerifiedRemoteTrip trip;

  /// [ActiveTripInfo.key] of the trip the rider agreed to replace; null when
  /// none was being tracked. Any other trip found then is left alone.
  final String? replaceTripKey;
}

enum RemoteTripOpenStatus {
  /// See [RemoteTripOpenResult.trip].
  verified,

  /// Cancelled, replaced, expired, already answered, or not this device's.
  closed,

  /// BusAPI could not be asked (offline, timeout, 5xx, signed out...): the
  /// request may still be open, and the rider can try again.
  unavailable,
}

@immutable
class RemoteTripOpenResult {
  const RemoteTripOpenResult._(this.status, [this.trip]);

  const RemoteTripOpenResult.verified(VerifiedRemoteTrip trip)
    : this._(RemoteTripOpenStatus.verified, trip);

  static const closed = RemoteTripOpenResult._(RemoteTripOpenStatus.closed);
  static const unavailable = RemoteTripOpenResult._(
    RemoteTripOpenStatus.unavailable,
  );

  final RemoteTripOpenStatus status;
  final VerifiedRemoteTrip? trip;
}

/// What to tell BusAPI about a remote trip request in the end.
@immutable
class RemoteTripReport {
  const RemoteTripReport(this.status, [this.reason]);

  static const started = RemoteTripReport('started');
  static const activeTrip = RemoteTripReport('declined', 'active_trip');

  final String status;
  final String? reason;

  bool get isStarted => status == 'started';

  @override
  bool operator ==(Object other) =>
      other is RemoteTripReport &&
      other.status == status &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(status, reason);

  @override
  String toString() => 'RemoteTripReport($status, $reason)';
}

/// The report for a start of the trip set up as [tripSessionId]: `started`
/// only when the monitor says it took up that very setting-up.
RemoteTripReport remoteTripReportForStart(
  TripMonitorStartOutcome outcome, {
  required String? tripSessionId,
}) {
  switch (outcome.status) {
    case TripMonitorStartStatus.started:
      return tripSessionId != null && outcome.tripSessionId == tripSessionId
          ? RemoteTripReport.started
          : const RemoteTripReport('failed', 'other');
    case TripMonitorStartStatus.activeTrip:
      return RemoteTripReport.activeTrip;
    case TripMonitorStartStatus.failed:
      return RemoteTripReport(
        'failed',
        outcome.reason == 'permission_required'
            ? 'permission_required'
            : 'other',
      );
    case TripMonitorStartStatus.paused:
    case TripMonitorStartStatus.unknown:
      return const RemoteTripReport('failed', 'other');
  }
}

/// What becomes of a remote request when [session], the trip the route
/// screen would start now, is no longer [trip] as BusAPI confirmed it; null
/// when it still is.
///
/// The screen stays usable while the request is being started, and what the
/// rider does there meanwhile — choosing a stop of their own (a setting-up
/// other than [acceptedTripSessionId], the one made when the request's stops
/// were applied), clearing one, turning to the other direction — leaves a
/// trip that was not asked for. It is not started, and the request is
/// reported as turned down on the device.
RemoteTripReport? remoteTripSetUpChange(
  VerifiedRemoteTrip trip,
  TripMonitorSession session, {
  required String? acceptedTripSessionId,
}) {
  if (acceptedTripSessionId == null) {
    // The request's stops were never applied on the screen.
    return const RemoteTripReport('failed', 'other');
  }
  final same =
      session.tripSessionId == acceptedTripSessionId &&
      session.providerName == trip.provider.name &&
      session.routeKey == trip.routeKey &&
      session.pathId == trip.pathId &&
      session.boardingStopId == trip.boardStopId &&
      session.destinationStopId == trip.destStopId;
  return same ? null : const RemoteTripReport('declined', 'user_declined');
}

enum RemoteTripReportResult {
  /// The server accepted the new status.
  accepted,

  /// The request is already finished (cancelled, expired, superseded...).
  closed,

  /// Network or server problem; nothing changed.
  failed,
}

/// Account-bound push registration and remote trip requests.
///
/// Everything is best effort: these calls must never block or break normal
/// app use, and the server owns all state.
class RemoteTripService {
  RemoteTripService._();

  static final instance = RemoteTripService._();

  @visibleForTesting
  http.Client? clientOverride;

  late final http.Client _defaultClient = NetworkClient();

  http.Client get _client => clientOverride ?? _defaultClient;

  bool get _signedIn => AuthTokenStore.token != null;

  static bool get supportsForegroundTrips =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// The latest change being sent, which the next one waits for; null when
  /// none is.
  Future<void>? _foregroundWrite;

  /// A foreground trip prompt is not a push registration or consent to
  /// start a trip. Serialize changes so an older enable can't undo opt-out.
  Future<void> syncForegroundTrips({required bool enabled}) {
    final token = AuthTokenStore.token;
    if (token == null || !supportsForegroundTrips) {
      return Future<void>.value();
    }
    final platform = defaultTargetPlatform == TargetPlatform.iOS
        ? 'ios'
        : 'android';
    final previous = _foregroundWrite;
    late final Future<void> write;
    write = () async {
      await previous;
      try {
        if (AuthTokenStore.token != token) return;
        await apiPut(
          _client,
          _uri('/api/v1/account/devices/current/foreground-trip'),
          headers: _headers(json: true),
          body: jsonEncode({'platform': platform, 'enabled': enabled}),
        );
      } catch (_) {
        // Older servers and transient failures must not block pending pulls.
      } finally {
        if (identical(_foregroundWrite, write)) _foregroundWrite = null;
      }
    }();
    return _foregroundWrite = write;
  }

  /// Whether this platform can start background trip tracking from a
  /// notification tap. This is never consent to start tracking silently.
  static String tripTrackingCapability({
    required bool isWeb,
    required TargetPlatform platform,
  }) {
    if (!isWeb &&
        (platform == TargetPlatform.android ||
            platform == TargetPlatform.iOS)) {
      return 'confirm';
    }
    return 'none';
  }

  Map<String, String> _headers({bool json = false}) =>
      ApiUserAgent.applyTo(json ? apiJsonContentHeaders : apiJsonHeaders);

  Uri _uri(String path) => Uri.parse('${ApiConfig.baseUrl}$path');

  /// Binds this device's FCM registration to the signed-in account so reminders and
  /// remote trip requests can reach it.
  Future<bool> registerPush(
    String installationId, {
    String? installationKey,
    String? appVersion,
    String? language,
    bool trackingEnabled = true,
  }) async {
    final fid = installationId.trim();
    if (!_signedIn || fid.isEmpty || (!kIsWeb && !supportsForegroundTrips)) {
      return false;
    }
    final platform = kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase();
    if (installationKey == null) return false;
    Future<http.Response> send({required bool routeShare}) => apiPut(
      _client,
      _uri('/api/v1/account/devices/current/push'),
      headers: _headers(json: true),
      body: jsonEncode({
        'fid': fid,
        'platform': platform,
        'installation_key': installationKey,
        'capabilities': {
          'trip_tracking': !trackingEnabled
              ? 'none'
              : tripTrackingCapability(
                  isWeb: kIsWeb,
                  platform: defaultTargetPlatform,
                ),
          'notifications': true,
          if (routeShare) 'route_share': true,
          'language': ?language,
          if (appVersion != null && appVersion.isNotEmpty)
            'app_version': appVersion,
        },
      }),
    );
    bool ok(http.Response response) =>
        response.statusCode >= 200 && response.statusCode < 300;
    try {
      final response = await send(routeShare: true);
      if (ok(response)) return true;
      // A server from before route shares rejects the unknown key; this
      // device still gets reminders and trip requests without it.
      if (response.statusCode == 422 &&
          _errorCode(response) == 'invalid_capabilities') {
        return ok(await send(routeShare: false));
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static String? _errorCode(http.Response response) {
    try {
      final body = apiDecodeJsonResponse(response);
      return body is Map ? body['code']?.toString() : null;
    } catch (_) {
      return null;
    }
  }

  /// All account operations still use the current login, never a Discord
  /// identity, account ID or device ID supplied by the UI.
  Future<({List<Map> devices, List<Map> links})> integrationDevices() async {
    final login = AuthTokenStore.token;
    if (login == null) throw const AuthTokenExpiredException();
    Future<List<Map>> list(String path, String field) async {
      final response = await apiGet(
        _client,
        _uri('/api/v1/account/$path'),
        headers: _headers(),
      );
      if (login != AuthTokenStore.token) {
        throw const AuthTokenExpiredException();
      }
      if (response.statusCode != 200) throw StateError('Account unavailable');
      final body = apiDecodeJsonResponse(response);
      if (body is! Map || body[field] is! List) throw const FormatException();
      return (body[field] as List).whereType<Map>().toList();
    }

    final (devices, links) = await (
      list('devices/targets', 'devices'),
      list('integrations/links', 'links'),
    ).wait;
    return (
      devices: devices,
      links: links.where((l) => l['client_id'] == 'discord-bot').toList(),
    );
  }

  Future<bool> unlinkDiscord({
    required String linkId,
    required String login,
  }) async {
    if (login != AuthTokenStore.token || !RegExp(r'^\d+$').hasMatch(linkId)) {
      return false;
    }
    try {
      final response = await _timed(
        _client.delete(
          _uri('/api/v1/account/integrations/links/$linkId'),
          headers: _headers(),
        ),
      );
      return login == AuthTokenStore.token && response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Unbinds the push token before signing out (the server also ignores it
  /// once the device token is revoked).
  Future<bool> unregisterPush() async {
    if (!_signedIn) {
      return true;
    }
    try {
      final response = await _timed(
        _client.delete(
          _uri('/api/v1/account/devices/current/push'),
          headers: _headers(),
        ),
      );
      return response.statusCode == 401 ||
          (response.statusCode >= 200 && response.statusCode < 300);
    } catch (_) {
      return false;
    }
  }

  /// Marks [requestId] opened, which BusAPI only allows for an open request
  /// sent to this device of the signed-in account, and answers with the
  /// request: the verification a trip may start from.
  Future<RemoteTripOpenResult> openRequest(String requestId) async {
    final id = requestId.trim();
    if (id.isEmpty) {
      return RemoteTripOpenResult.closed;
    }
    final login = AuthTokenStore.token;
    if (login == null) {
      return RemoteTripOpenResult.unavailable;
    }
    try {
      final response = await apiPost(
        _client,
        _uri('/api/v1/account/trip-requests/${Uri.encodeComponent(id)}/status'),
        headers: _headers(json: true),
        body: jsonEncode({'status': 'opened'}),
      );
      if (AuthTokenStore.token != login) return RemoteTripOpenResult.closed;
      if (response.statusCode == 409 || response.statusCode == 404) {
        return RemoteTripOpenResult.closed;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return RemoteTripOpenResult.unavailable;
      }
      final decoded = apiDecodeJsonResponse(response);
      if (decoded is Map<String, dynamic> && pushExpired(decoded)) {
        return RemoteTripOpenResult.closed;
      }
      final trip = decoded is Map
          ? VerifiedRemoteTrip.fromServer(
              Map<String, dynamic>.from(decoded),
              requestId: id,
            )
          : null;
      return trip == null
          ? RemoteTripOpenResult.unavailable
          : RemoteTripOpenResult.verified(trip);
    } catch (_) {
      return RemoteTripOpenResult.unavailable;
    }
  }

  /// Tells BusAPI the rider opened route share [shareId] on this device, so
  /// whoever sent it can see it arrived. Best effort: the route opens anyway.
  Future<bool> reportRouteShareOpened(String shareId) async {
    final id = shareId.trim();
    if (!_signedIn || !_pushIdPattern.hasMatch(id)) {
      return false;
    }
    try {
      final response = await apiPost(
        _client,
        _uri('/api/v1/account/route-shares/${Uri.encodeComponent(id)}/opened'),
        headers: _headers(json: true),
        body: '{}',
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<RemoteTripReportResult> reportStatus(
    String requestId,
    String status, {
    String? reason,
  }) async {
    if (!_signedIn || requestId.trim().isEmpty) {
      return RemoteTripReportResult.failed;
    }
    try {
      final response = await apiPost(
        _client,
        _uri(
          '/api/v1/account/trip-requests/${Uri.encodeComponent(requestId.trim())}/status',
        ),
        headers: _headers(json: true),
        body: jsonEncode({'status': status, 'reason': ?reason}),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return RemoteTripReportResult.accepted;
      }
      if (response.statusCode == 409 || response.statusCode == 404) {
        return RemoteTripReportResult.closed;
      }
      return RemoteTripReportResult.failed;
    } catch (_) {
      return RemoteTripReportResult.failed;
    }
  }

  /// Requests waiting for this device; used when no push arrived (push
  /// disabled, or the notification was dismissed).
  Future<List<RemoteTripRequest>> fetchPending() async {
    if (!_signedIn) {
      return const [];
    }
    try {
      final response = await apiGet(
        _client,
        _uri('/api/v1/account/trip-requests/pending'),
        headers: _headers(),
      );
      if (response.statusCode != 200) {
        return const [];
      }
      final decoded = apiDecodeJsonResponse(response);
      final items = decoded is Map ? decoded['requests'] : null;
      if (items is! List) {
        return const [];
      }
      return [
        for (final item in items)
          if (item is Map)
            ?RemoteTripRequest.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<T> _timed<T>(Future<T> future) => future.timeout(apiRequestTimeout);
}

typedef RemoteTripStatusSender =
    Future<RemoteTripReportResult> Function(
      String requestId,
      String status, {
      String? reason,
    });

/// Sends the final word on remote trip requests, and keeps at it.
///
/// A trip that started is no less started because the network was down when
/// it did: a report that could not be sent is tried again with growing waits
/// (and at once when [retryNow] is called, e.g. when the app comes back),
/// until BusAPI takes it or says the request is closed. The waits add up to
/// about as long as a request lives.
class RemoteTripStatusReporter {
  RemoteTripStatusReporter({
    RemoteTripStatusSender? send,
    this.retryDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(minutes: 1),
      Duration(minutes: 2),
      Duration(minutes: 5),
      Duration(minutes: 10),
    ],
    Timer Function(Duration delay, void Function() callback)? schedule,
  }) : _send = send ?? RemoteTripService.instance.reportStatus,
       _schedule = schedule ?? Timer.new;

  static final instance = RemoteTripStatusReporter();

  final RemoteTripStatusSender _send;
  final Timer Function(Duration, void Function()) _schedule;
  final List<Duration> retryDelays;
  final Map<String, _PendingRemoteTripReport> _pending = {};

  /// Whether a report for [requestId] is waiting to be sent again.
  bool isPending(String requestId) => _pending.containsKey(requestId);

  /// Reports [status] for [requestId]; the result is the first attempt's.
  /// A newer report for the same request takes the place of one still
  /// waiting.
  Future<RemoteTripReportResult> report(
    String requestId,
    String status, {
    String? reason,
  }) {
    _pending.remove(requestId)?.timer?.cancel();
    final pending = _PendingRemoteTripReport(status, reason);
    _pending[requestId] = pending;
    return _attempt(requestId, pending);
  }

  /// Sends every waiting report now.
  void retryNow() {
    for (final entry in _pending.entries.toList()) {
      final pending = entry.value;
      if (pending.inFlight) {
        continue;
      }
      if (pending.timer != null) {
        // The wait cut short is not used up. Coming back to the app several
        // times without a network would otherwise run through all of them.
        pending.timer!.cancel();
        pending.timer = null;
        pending.attempts--;
      }
      unawaited(_attempt(entry.key, pending));
    }
  }

  Future<RemoteTripReportResult> _attempt(
    String requestId,
    _PendingRemoteTripReport pending,
  ) async {
    if (pending.login != AuthTokenStore.token) {
      _pending.remove(requestId);
      return RemoteTripReportResult.closed;
    }
    pending.inFlight = true;
    final result = await _send(
      requestId,
      pending.status,
      reason: pending.reason,
    );
    pending.inFlight = false;
    if (!identical(_pending[requestId], pending)) {
      return result;
    }
    if (result != RemoteTripReportResult.failed ||
        pending.attempts >= retryDelays.length) {
      _pending.remove(requestId);
      return result;
    }
    final delay = retryDelays[pending.attempts++];
    pending.timer = _schedule(delay, () {
      pending.timer = null;
      if (identical(_pending[requestId], pending) && !pending.inFlight) {
        unawaited(_attempt(requestId, pending));
      }
    });
    return result;
  }
}

class _PendingRemoteTripReport {
  _PendingRemoteTripReport(this.status, this.reason);

  final String status;
  final String? reason;
  final String? login = AuthTokenStore.token;
  int attempts = 0;
  bool inFlight = false;
  Timer? timer;
}

enum RemoteTripOpenDecisionKind {
  /// Already answered, or being opened right now.
  ignored,

  /// The request is over; nothing starts.
  closed,

  /// BusAPI could not confirm it; nothing starts, and it can be tried again.
  unavailable,

  /// The rider kept the trip they are on; `declined/active_trip` is reported.
  keptActiveTrip,

  /// Start [RemoteTripOpenDecision.launch].
  start,
}

@immutable
class RemoteTripOpenDecision {
  const RemoteTripOpenDecision._(this.kind, [this.launch]);

  final RemoteTripOpenDecisionKind kind;
  final RemoteTripLaunch? launch;
}

/// Decides what a tapped (or accepted) remote trip request does, before any
/// screen opens.
///
/// Only a request BusAPI confirms is open for this device may start, and an
/// answer is final only once BusAPI gave one: a request that could not be
/// checked is not marked handled, so the rider can try it again. A trip the
/// device is already tracking is kept unless the rider, shown both, agrees
/// to replace it.
class RemoteTripOpener {
  RemoteTripOpener({
    Future<RemoteTripOpenResult> Function(String requestId)? verify,
    Future<ActiveTripInfo?> Function()? activeTrip,
    RemoteTripStatusReporter? reporter,
  }) : _verify = verify ?? RemoteTripService.instance.openRequest,
       _activeTrip = activeTrip ?? currentActiveTrip,
       _reporter = reporter ?? RemoteTripStatusReporter.instance;

  final Future<RemoteTripOpenResult> Function(String) _verify;
  final Future<ActiveTripInfo?> Function() _activeTrip;
  final RemoteTripStatusReporter _reporter;
  final Set<String> _handled = <String>{};
  final Set<String> _opening = <String>{};

  /// Whether [requestId] was answered, or is being opened now.
  bool isSettledOrOpening(String requestId) =>
      _handled.contains(requestId) || _opening.contains(requestId);

  Future<RemoteTripOpenDecision> open(
    String requestId, {
    Future<bool?> Function(VerifiedRemoteTrip trip)? confirmStart,
    required Future<bool> Function(
      ActiveTripInfo active,
      VerifiedRemoteTrip trip,
    )
    confirmReplace,
  }) async {
    final id = requestId.trim();
    if (id.isEmpty || _handled.contains(id) || !_opening.add(id)) {
      return const RemoteTripOpenDecision._(RemoteTripOpenDecisionKind.ignored);
    }
    try {
      final result = await _verify(id);
      final trip = result.trip;
      switch (result.status) {
        case RemoteTripOpenStatus.closed:
          _handled.add(id);
          return const RemoteTripOpenDecision._(
            RemoteTripOpenDecisionKind.closed,
          );
        case RemoteTripOpenStatus.unavailable:
          return const RemoteTripOpenDecision._(
            RemoteTripOpenDecisionKind.unavailable,
          );
        case RemoteTripOpenStatus.verified:
          break;
      }
      if (confirmStart != null) {
        final accepted = await confirmStart(trip!);
        if (accepted != true) {
          if (accepted == false) {
            _handled.add(id);
            unawaited(
              _reporter.report(id, 'declined', reason: 'user_declined'),
            );
          }
          return const RemoteTripOpenDecision._(
            RemoteTripOpenDecisionKind.ignored,
          );
        }
      }
      _handled.add(id);
      final active = await _activeTrip();
      if (active == null || trip!.isTrackedBy(active)) {
        return RemoteTripOpenDecision._(
          RemoteTripOpenDecisionKind.start,
          RemoteTripLaunch(trip: trip!),
        );
      }
      if (await confirmReplace(active, trip)) {
        return RemoteTripOpenDecision._(
          RemoteTripOpenDecisionKind.start,
          RemoteTripLaunch(trip: trip, replaceTripKey: active.key),
        );
      }
      unawaited(
        _reporter.report(
          id,
          RemoteTripReport.activeTrip.status,
          reason: RemoteTripReport.activeTrip.reason,
        ),
      );
      return const RemoteTripOpenDecision._(
        RemoteTripOpenDecisionKind.keptActiveTrip,
      );
    } finally {
      _opening.remove(id);
    }
  }

  /// The rider turned down a request shown without a push. Returns whether
  /// that was reported.
  ///
  /// The prompt can be answered long after it was shown, and the request
  /// may have been opened from its notification meanwhile — started, with
  /// `started` perhaps still waiting to be sent. An answer given by then,
  /// or still being given, stands: a stale prompt neither reports over it
  /// nor takes the place of a report waiting to be sent again.
  bool decline(String requestId) {
    final id = requestId.trim();
    if (id.isEmpty || isSettledOrOpening(id)) {
      return false;
    }
    _handled.add(id);
    unawaited(_reporter.report(id, 'declined', reason: 'user_declined'));
    return true;
  }
}
