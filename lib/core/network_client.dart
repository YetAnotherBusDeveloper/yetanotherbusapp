import 'dart:async';

import 'package:http/http.dart' as http;

import 'network_client_factory_stub.dart'
    if (dart.library.io) 'network_client_factory_io.dart';

/// One generation of connections. [retire] lets running requests finish and
/// drops the idle connections; [kill] cuts everything off at once.
class NetworkConnections {
  NetworkConnections(this.client, {required this.retire, required this.kill});

  final http.Client client;
  final void Function() retire;
  final void Function() kill;
}

/// The app's HTTP client, able to start over with new connections.
///
/// A kept-alive connection belongs to the network it was opened on. After
/// going from Wi-Fi to cellular, or after iOS suspended the app, it still
/// looks open, so requests sent on it hang until they time out. Every client
/// is told to start over when that happens; see `NetworkRecovery`.
class NetworkClient extends http.BaseClient {
  NetworkClient({NetworkConnections Function()? open})
    : _open = open ?? openNetworkConnections {
    _generation = _Generation(_open());
    _all.add(WeakReference(this));
  }

  static final List<WeakReference<NetworkClient>> _all = [];

  /// The phone moved to another network: nothing on the old one can finish.
  static void restartAll() => _forAll((client) => client._killAll());

  /// Idle connections may have died while the app was suspended.
  static void dropAllIdle() => _forAll((client) => client.dropIdle());

  static void _forAll(void Function(NetworkClient client) action) {
    _all.removeWhere((entry) => entry.target == null);
    for (final entry in _all.toList()) {
      if (entry.target case final client?) action(client);
    }
  }

  final NetworkConnections Function() _open;
  _Generation? _generation;
  bool _closed = false;

  /// New requests get new connections; the ones under way may finish.
  void dropIdle() {
    final old = _generation;
    _generation = null;
    if (old == null) return;
    old.connections.retire();
    _retired.add(old);
    if (_retired.length > _maxRetired) _retired.removeAt(0);
  }

  void _killAll() {
    for (final old in [..._retired, ?_generation]) {
      old.lost.complete();
      old.connections.kill();
    }
    _retired.clear();
    _generation = null;
  }

  /// Retired connections whose last requests can still be cut off.
  final List<_Generation> _retired = [];
  static const _maxRetired = 3;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final generation = _current(request.url);
    try {
      return await _sendOn(generation, request);
    } catch (_) {
      // Only a request the server may safely see twice, and only when the
      // network it was sent on is gone.
      if (!generation.lost.isCompleted || _closed || !_isRepeatable(request)) {
        rethrow;
      }
      return _sendOn(_current(request.url), _copy(request));
    }
  }

  _Generation _current(Uri url) {
    if (_closed) {
      throw http.ClientException('Client is already closed.', url);
    }
    return _generation ??= _Generation(_open());
  }

  Future<http.StreamedResponse> _sendOn(
    _Generation generation,
    http.BaseRequest request,
  ) {
    return Future.any([
      generation.connections.client.send(request),
      generation.lost.future.then<http.StreamedResponse>(
        (_) => throw http.ClientException('Network changed', request.url),
      ),
    ]);
  }

  static bool _isRepeatable(http.BaseRequest request) =>
      (request.method == 'GET' || request.method == 'HEAD') &&
      (request.contentLength ?? 0) == 0;

  static http.BaseRequest _copy(http.BaseRequest request) =>
      http.AbortableRequest(
          request.method,
          request.url,
          abortTrigger: request is http.Abortable ? request.abortTrigger : null,
        )
        ..headers.addAll(request.headers)
        ..followRedirects = request.followRedirects
        ..maxRedirects = request.maxRedirects
        ..persistentConnection = request.persistentConnection;

  @override
  void close() {
    _closed = true;
    _killAll();
  }
}

class _Generation {
  _Generation(this.connections);

  final NetworkConnections connections;
  final Completer<void> lost = Completer<void>();
}
