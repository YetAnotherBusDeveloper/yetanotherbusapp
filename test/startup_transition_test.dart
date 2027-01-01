import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dynamic_color/test_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/app/bus_app.dart';
import 'package:taiwanbus_flutter/core/app_launch_service.dart';
import 'package:taiwanbus_flutter/screens/onboarding_screen.dart';
import 'package:taiwanbus_flutter/screens/search_screen.dart';
import 'package:taiwanbus_flutter/widgets/startup_transition.dart';
import 'package:taiwanbus_flutter/widgets/yabus_logo.dart';

import 'support/ad_test_controller.dart';
import 'support/fake_location.dart';
import 'support/memory_bus_repository.dart';

const _screen = Size(393, 852);
const _pixelRatio = 3.0;
final _appKey = GlobalKey();

/// The pixels of [part] of the app, in logical pixels.
Future<Uint8List> _pixels(WidgetTester tester, Rect part) async {
  final boundary =
      _appKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await (boundary.debugLayer! as OffsetLayer).toImage(
      part,
      pixelRatio: _pixelRatio,
    );
    return (await image.toByteData())!.buffer.asUint8List();
  }))!;
}

/// How many pixels differ by more than the soft edge of a shape.
int _differences(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var count = 0;
  for (var i = 0; i < a.length; i += 4) {
    if ((a[i] - b[i]).abs() > 110) count++;
  }
  return count;
}

/// The launch screen's colour in the asset catalog.
Color _launchBackground(Brightness brightness) {
  final file = File(
    'ios/YABus/Assets.xcassets/LaunchBackground.colorset/Contents.json',
  );
  final colors = (jsonDecode(file.readAsStringSync()) as Map)['colors'] as List;
  final isDark = brightness == Brightness.dark;
  final components =
      ((colors.cast<Map>().singleWhere(
                (color) => color.containsKey('appearances') == isDark,
              )['color']
              as Map)['components']
          as Map);
  int channel(String name) => int.parse(components[name] as String);
  return Color.fromARGB(255, channel('red'), channel('green'), channel('blue'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const homeChannel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/home_integration',
  );
  const launchChannel = MethodChannel(
    'tw.avianjay.taiwanbus.flutter/app_launch',
  );
  final originalLocation = GeolocatorPlatform.instance;

  setUp(() {
    DynamicColorTestingUtils.setMockDynamicColors();
    GeolocatorPlatform.instance = FakeLocation();
    messenger.setMockMethodCallHandler(homeChannel, (_) async => null);
  });
  tearDown(() {
    GeolocatorPlatform.instance = originalLocation;
    messenger
      ..setMockMethodCallHandler(homeChannel, null)
      ..setMockMethodCallHandler(launchChannel, null);
  });

  /// Shows the first frame of the app with one saved route, then runs [body].
  void startupTest(
    String description,
    Future<void> Function(WidgetTester tester, StartupAnimation startup) body, {
    Brightness brightness = Brightness.light,
    bool reduceMotion = false,
    bool isFirstLaunch = false,
    Future<void> Function()? before,
  }) {
    testWidgets(description, (tester) async {
      SharedPreferences.setMockInitialValues({
        'app_settings': jsonEncode({
          'hasCompletedOnboarding': !isFirstLaunch,
          'showWeatherInAppBar': false,
          // Keep pixel comparisons independent of native ad views.
          'enableAds': false,
          // Not the host machine's Discord.
          'desktopDiscordPresenceEnabled': false,
        }),
        'favorite_groups': jsonEncode({
          '收藏': [
            {
              'type': 'route',
              'provider': 'tpe',
              'routeKey': 1,
              'routeId': 'TPE1',
              'routeName': '307',
            },
          ],
        }),
      });
      await before?.call();
      tester.view
        ..devicePixelRatio = _pixelRatio
        ..physicalSize = _screen * _pixelRatio
        ..padding = const FakeViewPadding(top: 177, bottom: 102);
      tester.platformDispatcher
        ..localesTestValue = const [Locale('zh', 'TW')]
        ..platformBrightnessTestValue = brightness
        ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
          reduceMotion: reduceMotion,
        );
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final controller = await createAdTestController(
        repository: MemoryBusRepository(),
      );
      await controller.initializeForFirstFrame();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final startup = StartupAnimation();
        await tester.pumpWidget(
          RepaintBoundary(
            key: _appKey,
            child: BusApp(
              controller: controller,
              analytics: controller.analytics,
              startup: startup,
            ),
          ),
        );
        await body(tester, startup);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      } finally {
        debugDefaultTargetPlatformOverride = null;
        controller.dispose();
      }
    });
  }

  /// Runs the clock in steps, so data loads on the way as it does on a phone.
  Future<void> advance(WidgetTester tester, int milliseconds) async {
    for (var passed = 0; passed < milliseconds; passed += 50) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  double opacityOf(WidgetTester tester, Finder finder) => tester
      .widgetList<FadeTransition>(
        find.ancestor(of: finder, matching: find.byType(FadeTransition)),
      )
      .fold(1, (opacity, fade) => opacity * fade.opacity.value);

  final search = find.text('搜尋路線或站牌');

  test('the logo keeps its windows on every platform', () {
    const window = Offset(137, 122);
    const wall = Offset(137, 165);
    expect(YabusLogo.body.contains(window), isFalse);
    expect(YabusLogo.body.contains(wall), isTrue);
    // The web would otherwise fill the windows of the combined path.
    expect(YabusLogo.body.fillType, PathFillType.evenOdd);
  });

  test('the logo is the one of the asset', () {
    final asset = File('assets/branding/icon.svg').readAsStringSync();
    expect(YabusLogo.pathData, [
      for (final path in RegExp(r' d="([^"]*)"').allMatches(asset)) path[1],
    ]);
  });

  for (final (brightness, isFirstLaunch) in [
    for (final brightness in Brightness.values) ...[
      (brightness, false),
      (brightness, true),
    ],
  ]) {
    startupTest(
      'the first frame is the launch screen in ${brightness.name}, '
      'first launch: $isFirstLaunch',
      (tester, startup) async {
        expect(opacityOf(tester, isFirstLaunch ? find.text('開始') : search), 0);
        const picture = Size.square(200);
        final part = Alignment.center.inscribe(picture, Offset.zero & _screen);
        // `LaunchScreen.storyboard` centres this picture on a plain colour.
        final launch = await tester.runAsync(() async {
          final folder =
              'ios/YABus/Assets.xcassets/LaunchImage.imageset/LaunchImage';
          final dark = brightness == Brightness.dark ? 'Dark' : '';
          final codec = await ui.instantiateImageCodec(
            await File('$folder$dark@3x.png').readAsBytes(),
          );
          final recorder = ui.PictureRecorder();
          final pixels = picture * _pixelRatio;
          final canvas = Canvas(recorder)
            ..drawColor(_launchBackground(brightness), BlendMode.src);
          paintImage(
            canvas: canvas,
            rect: Offset.zero & pixels,
            image: (await codec.getNextFrame()).image,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
          );
          final image = await recorder.endRecording().toImage(
            pixels.width.round(),
            pixels.height.round(),
          );
          return (await image.toByteData())!.buffer.asUint8List();
        });
        // The logo covers about 98,000 pixels here. Only its edges may differ:
        // half a point off already makes 3,000 differences.
        expect(
          _differences(await _pixels(tester, part), launch!),
          lessThan(2000),
        );
        await advance(tester, 2300);
      },
      brightness: brightness,
      isFirstLaunch: isFirstLaunch,
    );
  }

  for (final brightness in Brightness.values) {
    startupTest('the clock of the phone is readable in ${brightness.name}', (
      tester,
      startup,
    ) async {
      await advance(tester, 1200);
      expect(SystemChrome.latestStyle!.statusBarBrightness, brightness);
    }, brightness: brightness);
  }

  startupTest('the logo lands in the title without a jump', (
    tester,
    startup,
  ) async {
    const title = Rect.fromLTWH(0, 59, 200, 56);
    await tester.pump();
    await advance(tester, 900);
    expect(startup.isSettled, isFalse);
    final landed = await _pixels(tester, title);

    await advance(tester, 100);
    expect(startup.isSettled, isTrue);
    expect(_differences(await _pixels(tester, title), landed), 0);
    expect(opacityOf(tester, search), 1);
    expect(opacityOf(tester, find.text('307').first), 1);
    expect(
      find.descendant(
        of: find.byType(StartupWordmark),
        matching: find.byType(ClipPath),
      ),
      findsNothing,
    );
  });

  startupTest('the app can be used while the logo is flying', (
    tester,
    startup,
  ) async {
    await tester.pump();
    await advance(tester, 550);
    expect(startup.isSettled, isFalse);
    await tester.tap(search);
    await advance(tester, 700);
    expect(find.byType(SearchScreen), findsOneWidget);
  });

  startupTest('a layout choice during the entrance survives its last frame', (
    tester,
    startup,
  ) async {
    await tester.pump();
    await advance(tester, 750);
    expect(startup.isSettled, isFalse);
    await tester.tap(find.text('切回舊版'));
    await advance(tester, 700);
    expect(startup.isSettled, isTrue);
    expect(find.text('全公車地圖'), findsOneWidget);
    expect(search, findsNothing);
  });

  startupTest('the bus of the first launch drives into the title', (
    tester,
    startup,
  ) async {
    const title = Rect.fromLTWH(0, 59, 200, 56);
    final arriving = find.descendant(
      of: find.byType(StartupWordmark),
      matching: find.byType(ClipPath),
    );
    await tester.pump();
    // Nobody has to wait for the city to light up.
    await advance(tester, 1100);
    expect(startup.isSettled, isFalse);
    await tester.tap(find.text('開始'));
    await advance(tester, 1200);
    expect(startup.isSettled, isTrue);
    await tester.tap(find.text('繼續'));
    await advance(tester, 2800);
    await tester.tap(find.text('完成'));
    // The pages step aside first.
    for (var i = 0; i < 10 && arriving.evaluate().isEmpty; i++) {
      await advance(tester, 50);
    }
    expect(arriving, findsNWidgets(5));
    late Uint8List landed;
    while (arriving.evaluate().isNotEmpty) {
      landed = await _pixels(tester, title);
      await advance(tester, 50);
    }
    expect(_differences(await _pixels(tester, title), landed), 0);
    expect(opacityOf(tester, search), 1);
  }, isFirstLaunch: true);

  startupTest('Reduce Motion only fades the launch screen out', (
    tester,
    startup,
  ) async {
    expect(opacityOf(tester, search), 1);
    final place = tester.getTopLeft(search);
    await tester.pump();
    await advance(tester, 200);
    expect(tester.getTopLeft(search), place);
    await advance(tester, 250);
    expect(startup.isSettled, isTrue);
  }, reduceMotion: true);

  // The service reads the launch action once per process, and only listens from
  // then on, so these two come last and in this order.
  startupTest(
    'a page opened from a widget comes without it',
    (tester, startup) async {
      expect(startup.isSettled, isTrue);
      expect(opacityOf(tester, search), 1);
      await advance(tester, 600);
      expect(find.byType(SearchScreen), findsOneWidget);
    },
    before: () async {
      messenger.setMockMethodCallHandler(
        launchChannel,
        (call) async => call.method == 'takeInitialLaunchAction'
            ? {'target': 'internal_location', 'location': '/search'}
            : null,
      );
      await AppLaunchService.instance.initialize();
    },
  );

  startupTest(
    'signing in works before the first launch is finished',
    (tester, startup) async {
      Future<void> receive(Map<String, Object> action) =>
          messenger.handlePlatformMessage(
            launchChannel.name,
            launchChannel.codec.encodeMethodCall(
              MethodCall('onLaunchAction', action),
            ),
            (_) {},
          );
      await receive({'target': 'internal_location', 'location': '/search'});
      await advance(tester, 600);
      expect(find.byType(SearchScreen), findsNothing);
      await receive({'target': 'auth_callback', 'error': 'refused'});
      await advance(tester, 600);
      expect(find.textContaining('登入失敗'), findsOneWidget);
      expect(find.byType(OnboardingScreen), findsOneWidget);
    },
    isFirstLaunch: true,
    reduceMotion: true,
  );
}
