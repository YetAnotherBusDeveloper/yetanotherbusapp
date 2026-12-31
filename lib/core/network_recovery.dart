import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'network_client.dart';

/// Gets the app loading again after the phone changed networks, without the
/// rider having to close and reopen it.
class NetworkRecovery {
  NetworkRecovery._();

  static final instance = NetworkRecovery._();

  /// A switch arrives as several events (Wi-Fi, none, cellular).
  static const _settle = Duration(milliseconds: 500);

  final _restored = _Signal();
  Set<ConnectivityResult>? _network;
  bool _wasOffline = false;
  Timer? _settling;
  StreamSubscription<List<ConnectivityResult>>? _changes;
  AppLifecycleListener? _lifecycle;

  /// Fires once the app is on a new network with new connections.
  Listenable get restored => _restored;

  /// Call before the first screen exists, so that connections are renewed
  /// before the screens refresh on resume.
  void start({Stream<List<ConnectivityResult>>? changes}) {
    if (_changes != null || (kIsWeb && changes == null)) return;
    _changes = (changes ?? Connectivity().onConnectivityChanged).listen(
      _onChange,
      onError: (Object _) {},
    );
    _lifecycle = AppLifecycleListener(onShow: NetworkClient.dropAllIdle);
  }

  void _onChange(List<ConnectivityResult> results) {
    final network = results.toSet()..remove(ConnectivityResult.none);
    if (network.isEmpty) {
      _wasOffline = true;
      _settling?.cancel();
      return;
    }
    final previous = _network;
    final changed = previous != null && !setEquals(previous, network);
    // The first report only says where the app started.
    // Back to the old one within a moment still broke its connections.
    final switching = _settling?.isActive ?? false;
    if (!changed && !_wasOffline && !switching) {
      _network = network;
      return;
    }
    _settling?.cancel();
    _settling = Timer(_settle, () {
      _network = network;
      _wasOffline = false;
      NetworkClient.restartAll();
      _restored.notify();
    });
  }

  @visibleForTesting
  Future<void> stop() async {
    _settling?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
    final changes = _changes;
    _changes = null;
    _network = null;
    _wasOffline = false;
    await changes?.cancel();
  }
}

class _Signal extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// Tells a screen when to load again. Screens that keep themselves up to date
/// refresh at once; the others only if they are showing an error.
mixin NetworkRecoveryMixin<T extends StatefulWidget> on State<T> {
  void onNetworkRestored();

  void _handleRestored() {
    if (mounted) onNetworkRestored();
  }

  @override
  void initState() {
    super.initState();
    NetworkRecovery.instance.restored.addListener(_handleRestored);
  }

  @override
  void dispose() {
    NetworkRecovery.instance.restored.removeListener(_handleRestored);
    super.dispose();
  }
}
