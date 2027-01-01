import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/android_home_integration.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/widgets/platform_map_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/home_integration',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(Future<Object?> Function() reply) {
    messenger.setMockMethodCallHandler(channel, (call) {
      expect(call.method, 'isGooglePlayServicesAvailable');
      return reply();
    });
  }

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    AndroidHomeIntegration.hasGooglePlayServices = true;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('Android without Google Play services always uses OSM', () async {
    answer(() async => false);
    await AndroidHomeIntegration.detectGooglePlayServices();

    expect(supportsGoogleMapsProvider, isFalse);
    expect(useGoogleMapsProviderFor(MobileMapProvider.googleMaps), isFalse);
  });

  test('Android with Google Play services follows the setting', () async {
    answer(() async => true);
    await AndroidHomeIntegration.detectGooglePlayServices();

    expect(useGoogleMapsProviderFor(MobileMapProvider.googleMaps), isTrue);
    expect(useGoogleMapsProviderFor(MobileMapProvider.osm), isFalse);
  });

  test('a failed check leaves Google Maps available', () async {
    answer(() async => throw PlatformException(code: 'failed'));
    await AndroidHomeIntegration.detectGooglePlayServices();

    expect(supportsGoogleMapsProvider, isTrue);
  });

  test('iOS is unaffected', () {
    AndroidHomeIntegration.hasGooglePlayServices = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    expect(useGoogleMapsProviderFor(MobileMapProvider.googleMaps), isTrue);
  });
}
