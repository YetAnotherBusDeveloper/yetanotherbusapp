import 'dart:io';

import 'package:http/io_client.dart';

import 'network_client.dart';

NetworkConnections openNetworkConnections() {
  final client = HttpClient()
    // Leaves time for a second try within the API's 15 second deadline.
    ..connectionTimeout = const Duration(seconds: 8);
  return NetworkConnections(
    IOClient(client),
    retire: client.close,
    kill: () => client.close(force: true),
  );
}
