import 'package:http/http.dart' as http;

import 'network_client.dart';

/// The browser looks after its own connections.
NetworkConnections openNetworkConnections() {
  final client = http.Client();
  return NetworkConnections(client, retire: () {}, kill: () {});
}
