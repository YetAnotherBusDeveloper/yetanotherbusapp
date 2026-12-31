import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'network_client.dart';

NetworkConnections openNetworkConnections() {
  // Whoever set another client for this zone (`http.runWithClient`) gets it.
  final standard = http.Client();
  if (standard is! IOClient) {
    return NetworkConnections(standard, retire: () {}, kill: () {});
  }
  standard.close();
  final client = HttpClient()
    // Leaves time for a second try within the API's 15 second deadline.
    ..connectionTimeout = const Duration(seconds: 8);
  return NetworkConnections(
    IOClient(client),
    retire: client.close,
    kill: () => client.close(force: true),
  );
}
