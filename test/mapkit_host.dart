import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/widgets/apple_bus_map.dart';

/// Exercise the iOS wire protocol from the real bus screens on any host SDK.
/// This is not a MapKit renderer or a substitute for an iOS device run.
class MapKitHost {
  MapKitHost(WidgetTester tester, {bool available = true})
    : messenger = tester.binding.defaultBinaryMessenger {
    const probe = MethodChannel(AppleBusMap.viewType);
    messenger.setMockMethodCallHandler(probe, (call) async => available);
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        expect(call.arguments['viewType'], AppleBusMap.viewType);
        final id = call.arguments['id'];
        final channel = MethodChannel('${AppleBusMap.viewType}/$id');
        channels.add(channel);
        markers.clear();
        lines.clear();
        messenger.setMockMethodCallHandler(channel, (command) async {
          if (channel != channels.last) return null;
          commands.add(command);
          if (command.method == 'update') {
            final args = command.arguments;
            for (final key in args['remove']) {
              markers.remove(key);
            }
            for (final marker in args['markers']) {
              markers[marker['id']] = {
                ...?markers[marker['id']],
                ...marker as Map,
              };
            }
            if (args.containsKey('lines')) lines = List.of(args['lines']);
          }
          return null;
        });
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(probe, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
  }
  final TestDefaultBinaryMessenger messenger;
  final channels = <MethodChannel>[];
  final commands = <MethodCall>[];
  final markers = <String, Map<Object?, Object?>>{};
  List<dynamic> lines = [];
  Iterable<MethodCall> get moves =>
      commands.where((call) => call.method == 'move');
  Future<void> event(String method, [Object? args]) async {
    final channel = channels.last;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, args)),
      null,
    );
  }
}
