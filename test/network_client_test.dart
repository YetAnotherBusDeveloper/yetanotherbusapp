import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/api_http.dart';
import 'package:taiwanbus_flutter/core/network_client.dart';
import 'package:taiwanbus_flutter/core/network_client_factory_io.dart';
import 'package:taiwanbus_flutter/core/network_recovery.dart';

/// Connections that never answer until they are replaced.
class _Network {
  final opened = <int>[];
  final killed = <int>[];
  final retired = <int>[];
  final requests = <String>[];
  var working = false;

  NetworkConnections open() {
    final id = opened.length;
    opened.add(id);
    final answers = working;
    return NetworkConnections(
      MockClient((request) {
        requests.add('$id ${request.method} ${request.headers['x-test']}');
        return answers
            ? Future.value(http.Response('ok $id', 200))
            : Completer<http.Response>().future;
      }),
      retire: () => retired.add(id),
      kill: () => killed.add(id),
    );
  }
}

void main() {
  final uri = Uri.parse('https://example.invalid/bus');

  test(
    'a request stuck on the old network is sent again on the new one',
    () async {
      final network = _Network();
      final client = NetworkClient(open: network.open);
      addTearDown(client.close);
      final answer = client.get(uri, headers: {'x-test': 'a'});
      await pumpEventQueue();
      network.working = true;
      NetworkClient.restartAll();

      expect((await answer).body, 'ok 1');
      expect(network.killed, [0]);
      expect(network.requests, ['0 GET a', '1 GET a']);
    },
  );

  test('a request that changes something is not sent twice', () async {
    final network = _Network();
    final client = NetworkClient(open: network.open);
    addTearDown(client.close);
    final answer = expectLater(
      client.post(uri, body: 'x'),
      throwsA(isA<http.ClientException>()),
    );
    await pumpEventQueue();
    network.working = true;
    NetworkClient.restartAll();
    await answer;
    expect(network.requests, hasLength(1));
  });

  test('a time-out leaves the old connections behind', () async {
    final network = _Network();
    final client = NetworkClient(open: network.open);
    addTearDown(client.close);
    final api = TimedHttpClient(
      client,
      timeout: const Duration(milliseconds: 30),
    );
    await expectLater(api.get(uri), throwsA(isA<TimeoutException>()));
    network.working = true;
    expect((await api.get(uri)).body, 'ok 1');
  });

  test('a late time-out leaves newer connections alone', () async {
    final network = _Network();
    final client = NetworkClient(open: network.open);
    addTearDown(client.close);
    final old = client.connections;
    NetworkClient.dropAllIdle();
    network.working = true;
    expect((await client.get(uri)).body, 'ok 1');
    client.dropIdle(of: old);
    expect((await client.get(uri)).body, 'ok 1');
  });

  test('waking up does not cancel a request that is connecting', () async {
    final network = _Network();
    final client = NetworkClient(open: network.open);
    addTearDown(client.close);
    unawaited(client.get(uri).then((_) {}, onError: (_) {}));
    await pumpEventQueue();
    NetworkClient.dropAllIdle();
    await pumpEventQueue();
    expect(network.retired, isEmpty);
    // Nor does it keep the next one waiting for that.
    network.working = true;
    expect((await client.get(uri)).body, 'ok 1');
    expect(network.retired, isEmpty);
  });

  test('an answer cut off halfway is asked for again', () async {
    var opened = 0;
    final halfway = StreamController<List<int>>();
    final client = NetworkClient(
      open: () {
        final first = opened++ == 0;
        return NetworkConnections(
          MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              first ? halfway.stream : Stream.value(utf8.encode('whole')),
              200,
            ),
          ),
          retire: () {},
          kill: () {
            if (first) {
              halfway.addError(http.ClientException('Connection closed'));
              unawaited(halfway.close());
            }
          },
        );
      },
    );
    addTearDown(client.close);
    final answer = TimedHttpClient(client).get(uri);
    halfway.add(utf8.encode('wh'));
    await pumpEventQueue();
    NetworkClient.restartAll();
    expect((await answer).body, 'whole');
    expect(opened, 2);
  });

  test('a silent kept-alive socket is not used after a restart', () async {
    // flutter_test replaces HttpClient with one that never connects.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    // The first connection answers once and then goes quiet, as one does
    // when the phone has left its Wi-Fi.
    var connections = 0;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final sockets = <Socket>[];
    server.listen((socket) {
      sockets.add(socket);
      final first = connections++ == 0;
      var answered = 0;
      socket.listen((_) {
        if (first && answered++ > 0) return;
        const body = 'bus';
        socket.add(
          utf8.encode(
            'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\n'
            'Connection: keep-alive\r\n\r\n$body',
          ),
        );
      }, onError: (_) {});
    });
    addTearDown(() {
      for (final socket in sockets) {
        socket.destroy();
      }
    });
    final client = NetworkClient(open: openNetworkConnections);
    addTearDown(client.close);
    final local = Uri.parse('http://127.0.0.1:${server.port}/');
    expect((await client.get(local)).body, 'bus');
    final stuck = client.get(local);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(connections, 1);
    NetworkClient.restartAll();
    final response = await stuck.timeout(const Duration(seconds: 5));
    expect(response.body, 'bus');
    expect(connections, 2);
  });

  testWidgets('switching networks signals once, starting up does not', (
    tester,
  ) async {
    final events = StreamController<List<ConnectivityResult>>();
    final recovery = NetworkRecovery.instance..start(changes: events.stream);
    var signals = 0;
    void count() => signals++;
    recovery.restored.addListener(count);

    Future<void> report(ConnectivityResult result) async {
      events.add([result]);
      await tester.pump();
    }

    await report(ConnectivityResult.wifi);
    await tester.pump(const Duration(seconds: 1));
    expect(signals, 0);

    await report(ConnectivityResult.none);
    await report(ConnectivityResult.mobile);
    await tester.pump(const Duration(seconds: 1));
    expect(signals, 1);

    await report(ConnectivityResult.mobile);
    await tester.pump(const Duration(seconds: 1));
    expect(signals, 1);

    await report(ConnectivityResult.none);
    await tester.pump(const Duration(seconds: 1));
    expect(signals, 1);
    await report(ConnectivityResult.mobile);
    await tester.pump(const Duration(seconds: 1));
    expect(signals, 2);

    // Back again within a moment: the next real switch must still count.
    await report(ConnectivityResult.wifi);
    await report(ConnectivityResult.mobile);
    await tester.pump(const Duration(seconds: 1));
    expect(signals, 3);
    await report(ConnectivityResult.wifi);
    await tester.pump(const Duration(seconds: 1));
    expect(signals, 4);

    recovery.restored.removeListener(count);
    // Closing a stream finishes in real time only.
    unawaited(recovery.stop());
    unawaited(events.close());
  });
}
