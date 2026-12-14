import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/transfer_options.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/stop_transfer_options.dart';

const wenxin = StopInfo(
  routeKey: 4030,
  pathId: 0,
  stopId: 21828,
  stopName: '捷運文心森林公園站(文心路)',
  stopNameEn: 'MRT Wenxin Forest Park Station (Wenxin Road)',
  sequence: 43,
  lat: 24.146328,
  lon: 120.646883,
);

// Both Xiangshang Road platforms serve the same route numbers but in
// opposite directions. Keep the Taichung stop IDs to check the selection.
NearbyStopResult _row(int route, int path, int id, String to, double meters) {
  final here = meters == 0;
  final closer = meters < 80;
  return NearbyStopResult(
    route: RouteSummary.fromMap({
      'provider': 'txg',
      'route_id': 'TXG$route',
      'route_key': route,
      'route_name': '$route',
      'description': to,
    }),
    stop: StopInfo(
      routeKey: route,
      pathId: path,
      stopId: id,
      stopName: here ? wenxin.stopName : '捷運文心森林公園站(向上路)',
      stopNameEn: here
          ? wenxin.stopNameEn
          : 'MRT Wenxin Forest Park Station (Xiangshang Road)',
      sequence: 1,
      lat: here ? wenxin.lat : (closer ? 24.14681 : 24.146758),
      lon: here ? wenxin.lon : (closer ? 120.647395 : 120.647526),
    ),
    distanceMeters: meters,
  );
}

class TransferController extends Fake
    with ChangeNotifier
    implements AppController {
  @override
  AppSettings settings = AppSettings.defaults();
  int calls = 0;

  @override
  Future<List<NearbyStopResult>> getNearbyStops({
    required double latitude,
    required double longitude,
    BusProvider? provider,
    double radiusMeters = 500,
    int limit = 20,
  }) async {
    calls++;
    return [
      _row(365, 0, 24129, '國安社區(宜寧中學)', 0),
      _row(73, 1, 21951, '統聯轉運站', 0),
      _row(365, 1, 24201, '高鐵臺中站', 74.64),
      _row(5, 0, 762, '僑光科技大學', 74.64),
      _row(89, 1, 2087, '嶺東科技大學', 74.64),
      _row(365, 0, 24130, '國安社區(宜寧中學)', 80.89),
      _row(5, 1, 789, '臺中車站', 80.89),
      _row(89, 0, 2053, '東門橋', 80.89),
    ];
  }
}

Widget transfers(
  TransferController controller,
  ValueChanged<NearbyStopResult> onTap,
) => StopTransferOptions(
  controller: controller,
  provider: BusProvider.txg,
  currentRouteId: 'TXG4030',
  stop: wenxin,
  onRouteSelected: onTap,
);

void main() {
  test('a rounded distance alone does not identify a transfer platform', () {
    final local = groupNearbyTransferStops([
      _row(365, 0, 24129, '國安社區(宜寧中學)', 0),
    ]);
    final nearby = groupNearbyTransferStops([
      _row(365, 1, 24201, '高鐵臺中站', 0.4),
    ]);
    expect(local.single.isAtStop(wenxin), isTrue);
    expect(nearby.single.isAtStop(wenxin), isFalse);
  });

  for (final config in [
    (
      width: 440.0,
      scale: 1.0,
      brightness: Brightness.light,
      locale: const Locale('zh', 'TW'),
    ),
    (
      width: 320.0,
      scale: 1.6,
      brightness: Brightness.dark,
      locale: const Locale('zh', 'TW'),
    ),
    (
      width: 320.0,
      scale: 2.0,
      brightness: Brightness.light,
      locale: const Locale('en'),
    ),
  ]) {
    testWidgets(
      'platform directions and selection in a real stop dialog $config',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(config.width, 740);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final controller = TransferController();
        NearbyStopResult? selected;
        await tester.pumpWidget(
          MaterialApp(
            locale: config.locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: ThemeData(brightness: config.brightness),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(config.scale)),
              child: SimpleDialog(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: transfers(controller, (row) => selected = row),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final l10n = AppLocalizations.of(
          tester.element(find.byType(StopTransferOptions)),
        );
        final same = config.locale.languageCode == 'zh' ? '同站轉乘' : 'Same stop';
        expect(find.text(l10n.transferRouteCount(same, 2)), findsOneWidget);
        expect(find.textContaining('365 往 高鐵臺中站'), findsOneWidget);
        expect(find.textContaining('365 往 國安社區(宜寧中學)'), findsOneWidget);
        expect(find.byType(ExpansionTile), findsNWidgets(3));
        expect(find.byType(Card), findsNothing);
        for (final header in find.byType(ExpansionTile).evaluate()) {
          expect(
            tester.getSize(find.byWidget(header.widget)).height,
            greaterThanOrEqualTo(48),
          );
        }
        final first = find.text('365');
        final direction = find.text('往 國安社區(宜寧中學)');
        expect(first, findsOneWidget);
        if (config.scale == 1) {
          expect(
            (tester.getCenter(first).dy - tester.getCenter(direction).dy).abs(),
            lessThan(2),
          );
        }
        final target = find
            .ancestor(of: first, matching: find.byType(InkWell))
            .first;
        expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(first);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(first),
          isSemantics(isButton: true, hasTapAction: true),
        );
        final other = find.textContaining('365 往 高鐵臺中站');
        await tester.ensureVisible(other);
        await tester.tap(other);
        await tester.pumpAndSettle();
        final toHsr = find.text('往 高鐵臺中站');
        await tester.ensureVisible(toHsr);
        await tester.tap(toHsr);
        expect(selected?.route.routeId, 'TXG365');
        expect(selected?.stop.pathId, 1);
        expect(selected?.stop.stopId, 24201);
        expect(other, findsNothing);
        final opposite = find.textContaining('365 往 國安社區(宜寧中學)');
        await tester.ensureVisible(opposite);
        await tester.tap(opposite);
        await tester.pumpAndSettle();
        final toGuoAn = find.text('往 國安社區(宜寧中學)').last;
        await tester.ensureVisible(toGuoAn);
        await tester.tap(toGuoAn);
        expect(selected?.route.routeId, 'TXG365');
        expect(selected?.stop.pathId, 0);
        expect(selected?.stop.stopId, 24130);
        expect(controller.calls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
