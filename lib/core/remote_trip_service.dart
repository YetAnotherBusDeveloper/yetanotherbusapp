import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';
import 'api_http.dart';
import 'api_user_agent.dart';
import 'auth_token_store.dart';

/// Push message types sent by BusAPI for account features
/// (see busapiserver `DISCORD_BOT.md`).
const remoteTripRequestPushType = 'trip_request';
const arrivalReminderPushType = 'arrival_reminder';

/// What a tapped (or foreground) account push asks the app to do.
@immutable
class RemotePushAction {
  const RemotePushAction({
    required this.type,
    required this.location,
    this.requestId,
  });

  /// [remoteTripRequestPushType] or [arrivalReminderPushType].
  final String type;

  /// In-app location (path + query), e.g. `/route/tpe/123?routeId=...`.
  final String location;

  /// Trip request ID for [remoteTripRequestPushType].
  final String? requestId;

  bool get isTripRequest => type == remoteTripRequestPushType;

  /// Parses FCM `data`. Returns null for other message types (for example
  /// announcements) or malformed payloads.
  static RemotePushAction? fromData(Map<String, dynamic> data) {
    final type = '${data['type'] ?? ''}'.trim();
    if (type != remoteTripRequestPushType && type != arrivalReminderPushType) {
      return null;
    }
    final location = appLocationFromLink('${data['link'] ?? ''}');
    if (location == null) {
      return null;
    }
    final requestId = '${data['request_id'] ?? ''}'.trim();
    if (type == remoteTripRequestPushType && requestId.isEmpty) {
      return null;
    }
    return RemotePushAction(
      type: type,
      location: location,
      requestId: requestId.isEmpty ? null : requestId,
    );
  }

  Map<String, String> toPayload() => <String, String>{
    'type': type,
    'link': location,
    'request_id': ?requestId,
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
  if (uri == null || !uri.path.startsWith('/route/')) {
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
    final requestId = '${json['request_id'] ?? ''}'.trim();
    final status = '${json['status'] ?? ''}'.trim();
    final appLink = '${json['app_link'] ?? ''}';
    final separator = appLink.contains('?') ? '&' : '?';
    final location = appLocationFromLink(
      '$appLink${separator}tripRequest=${Uri.encodeQueryComponent(requestId)}',
    );
    if (requestId.isEmpty || location == null) {
      return null;
    }
    if (status != 'pending' && status != 'delivered' && status != 'opened') {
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

  late final http.Client _defaultClient = http.Client();

  http.Client get _client => clientOverride ?? _defaultClient;

  bool get _signedIn => AuthTokenStore.token != null;

  /// Whether this platform can start background trip tracking from a
  /// notification tap. Only the Android app receives account pushes today.
  static String tripTrackingCapability({
    required bool isWeb,
    required TargetPlatform platform,
  }) {
    if (!isWeb && platform == TargetPlatform.android) {
      return 'confirm';
    }
    return 'none';
  }

  Map<String, String> _headers({bool json = false}) =>
      ApiUserAgent.applyTo(json ? apiJsonContentHeaders : apiJsonHeaders);

  Uri _uri(String path) => Uri.parse('${ApiConfig.baseUrl}$path');

  /// Binds this device's FCM token to the signed-in account so reminders and
  /// remote trip requests can reach it.
  Future<bool> registerPush(String fcmToken, {String? appVersion}) async {
    final token = fcmToken.trim();
    if (!_signedIn || token.isEmpty) {
      return false;
    }
    final platform = kIsWeb ? 'web' : 'android';
    try {
      final response = await apiPut(
        _client,
        _uri('/api/v1/account/devices/current/push'),
        headers: _headers(json: true),
        body: jsonEncode({
          'token': token,
          'platform': platform,
          'capabilities': {
            'trip_tracking': tripTrackingCapability(
              isWeb: kIsWeb,
              platform: defaultTargetPlatform,
            ),
            'notifications': true,
            if (appVersion != null && appVersion.isNotEmpty)
              'app_version': appVersion,
          },
        }),
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// Unbinds the push token before signing out (the server also ignores it
  /// once the device token is revoked).
  Future<void> unregisterPush() async {
    if (!_signedIn) {
      return;
    }
    try {
      await _timed(
        _client.delete(
          _uri('/api/v1/account/devices/current/push'),
          headers: _headers(),
        ),
      );
    } catch (_) {
      // Best effort.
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

  /// Requests waiting for this device; used when no push arrived (iOS, push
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
