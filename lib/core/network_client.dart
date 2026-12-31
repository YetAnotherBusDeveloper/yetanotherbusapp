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
  int _restarts = 0;

  /// Retired connections whose last answers can still be cut off.
  final List<_Generation> _retired = [];
  static const _maxRetired = 3;

  /// The connections in use, to pass to [dropIdle].
  Object? get connections => _generation;

  /// New requests get new connections; the ones under way may finish. With
  /// [of] given, only if those are still the ones in use: a late time-out on
  /// old connections says nothing about the new ones.
  void dropIdle({Object? of}) {
    final old = _generation;
    if (old == null || (of != null && !identical(of, old))) return;
    _generation = null;
    old.retire();
    _retired.add(old);
    if (_retired.length > _maxRetired) _retired.removeAt(0);
  }

  void _killAll() {
    final all = [..._retired, ?_generation];
    _restarts++;
    _retired.clear();
    _generation = null;
    for (final generation in all) {
      generation.kill();
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (_closed) {
      throw http.ClientException('Client is already closed.', request.url);
    }
    return (_generation ??= _Generation(_open())).send(request);
  }

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) =>
      retryAfterRestart(() => super.get(url, headers: headers));

  /// Runs [read] a second time if the network changed under the first one,
  /// also when that happened halfway through the answer. Only for requests
  /// the server may safely see twice.
  Future<T> retryAfterRestart<T>(Future<T> Function() read) async {
    final restarts = _restarts;
    try {
      return await read();
    } catch (_) {
      if (_restarts == restarts || _closed) rethrow;
      return read();
    }
  }

  @override
  void close() {
    _closed = true;
    _killAll();
  }
}

class _Generation {
  _Generation(this._connections);

  final NetworkConnections _connections;

  /// Requests still waiting for the start of their answer.
  final Set<Completer<http.StreamedResponse>> _waiting = {};
  bool _retired = false;

  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final answer = Completer<http.StreamedResponse>();
    _waiting.add(answer);
    _connections.client
        .send(request)
        .then(
          (response) {
            if (!answer.isCompleted) {
              answer.complete(response);
            } else {
              // Cut off meanwhile; nobody will read this.
              unawaited(
                response.stream.listen((_) {}, onError: (_) {}).cancel(),
              );
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!answer.isCompleted) answer.completeError(error, stack);
          },
        );
    try {
      return await answer.future;
    } finally {
      _waiting.remove(answer);
      if (_retired && _waiting.isEmpty) _connections.retire();
    }
  }

  /// Closing an HttpClient also cancels requests that are still connecting,
  /// so that waits for them.
  void retire() {
    _retired = true;
    if (_waiting.isEmpty) _connections.retire();
  }

  void kill() {
    for (final answer in _waiting.toList()) {
      if (!answer.isCompleted) {
        answer.completeError(http.ClientException('Network changed'));
      }
    }
    _connections.kill();
  }
}
