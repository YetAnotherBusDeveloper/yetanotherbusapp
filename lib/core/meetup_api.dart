import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';
import 'api_http.dart';
import 'api_user_agent.dart';
import 'auth_token_store.dart';

const meetupsEnabled = bool.fromEnvironment('YABUS_MEETUPS_ENABLED');

typedef MeetupCode = ({String code, DateTime expires});
typedef MeetupSnapshot = ({String label, DateTime expires});
typedef MeetupContact = ({
  String id,
  String? fingerprint,
  int revision,
  DateTime? pendingUntil,
  MeetupSnapshot? mine,
  MeetupSnapshot? theirs,
});

class MeetupFailure implements Exception {
  const MeetupFailure(this.status);
  final int status;
}

/// Only explicit, catalog-backed snapshots. Never send coordinates, names,
/// device identifiers or an account ID. The caller is the current bearer.
class MeetupApi {
  MeetupApi(this._token, {http.Client? client})
    : _transport = client ?? http.Client();

  final String _token;
  final http.Client _transport;
  late final _normal = TimedHttpClient(_transport);
  // TimedHttpClient cools down a whole origin after a 429. A failed pairing
  // attempt or poll must never prevent a stop from reaching the server.
  late final _revoke = TimedHttpClient(_transport);

  void close() => _transport.close();

  Future<Map<String, dynamic>> _request(
    String method,
    String action, {
    Map<String, Object>? body,
    bool revoke = false,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/api/v1/account/meetups$action');
    if (uri.scheme != 'https' &&
        !(kDebugMode && uri.scheme == 'http' && uri.host == '127.0.0.1')) {
      throw const MeetupFailure(403);
    }
    if (AuthTokenStore.token != _token) throw const MeetupFailure(401);
    final request = http.Request(method, uri)
      ..followRedirects = false
      ..headers.addAll(ApiUserAgent.applyTo(apiJsonContentHeaders));
    if (body != null) request.body = jsonEncode(body);
    final client = revoke ? _revoke : _normal;
    final response = await http.Response.fromStream(await client.send(request));
    if (AuthTokenStore.token != _token) throw const MeetupFailure(401);
    if (response.statusCode == 204) return const {};
    if (response.statusCode != 200) throw MeetupFailure(response.statusCode);
    return apiDecodeJsonResponse(response) as Map<String, dynamic>;
  }

  // Anchor to request start, not response receipt, so a slow response cannot
  // add time to a share. Server timestamps are whole seconds.
  DateTime _deadline(DateTime start, int serverTime, int expiry) =>
      start.add(Duration(seconds: expiry - serverTime - 1));

  Future<MeetupCode> code() async {
    final start = DateTime.now();
    final data = await _request('POST', '/code');
    return (
      code: data['code'] as String,
      expires: _deadline(
        start,
        data['server_time'] as int,
        data['expires_at'] as int,
      ),
    );
  }

  Future<void> approve(String code) async {
    await _request('POST', '/approve', body: {'code': code.trim()});
  }

  Future<List<MeetupContact>> contacts() async {
    final start = DateTime.now();
    final data = await _request('GET', '');
    DateTime deadline(Object? timestamp) =>
        _deadline(start, data['server_time'] as int, timestamp as int);

    MeetupSnapshot? snapshot(Object? value) {
      if (value is! Map) return null;
      final expires = deadline(value['expires_at']);
      if (!expires.isAfter(DateTime.now())) return null;
      final label = [
        value['route_name'] ?? value['route_id'],
        value['stop_name'] ?? value['stop_id'],
      ].whereType<String>().join(' · ');
      return (label: label, expires: expires);
    }

    final contacts = <MeetupContact>[];
    for (final row in (data['contacts'] as List).cast<Map>()) {
      final mutual = row['mutual'] == true;
      final pending = mutual ? null : deadline(row['pending_until']);
      if (pending != null && !pending.isAfter(DateTime.now())) continue;
      contacts.add((
        id: row['link_id'] as String,
        fingerprint: mutual ? row['fingerprint'] as String : null,
        revision: row['revision'] as int,
        pendingUntil: pending,
        mine: mutual ? snapshot(row['mine']) : null,
        theirs: mutual ? snapshot(row['theirs']) : null,
      ));
    }
    return contacts;
  }

  Future<void> share(
    MeetupContact contact, {
    required String routeId,
    String? rawStopId,
    required int minutes,
  }) async {
    if (contact.fingerprint == null) throw const MeetupFailure(409);
    await _request(
      'PUT',
      '/share',
      body: {
        'link_id': contact.id,
        'revision': contact.revision,
        'route_id': routeId,
        'stop_id': ?rawStopId,
        'minutes': minutes,
      },
    );
  }

  Future<void> stop({String? id}) async {
    await _request(
      'POST',
      id == null ? '/stop-all' : '/stop',
      body: id == null ? null : {'link_id': id},
      revoke: true,
    );
  }

  Future<void> disconnect(String id) async {
    await _request('POST', '/disconnect', body: {'link_id': id}, revoke: true);
  }
}
