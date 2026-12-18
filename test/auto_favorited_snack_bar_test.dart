import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/app_controller.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/widgets/auto_favorited_snack_bar.dart';

import 'support/ad_test_controller.dart';

void main() {
  testWidgets(
    '復原 removes only the auto-added favorite and persists the change',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      const group = AppController.autoFavoriteGroupName;
      const otherStop = FavoriteStop(
        provider: BusProvider.tpe,
        routeKey: 307,
        pathId: 1,
        stopId: 10,
      );
      await controller.addFavoriteStop(otherStop, groupName: group);
      Future<FavoriteStop?> visit() => controller.recordRouteSelection(
        provider: BusProvider.tpe,
        routeKey: 307,
        routeName: '307',
        pathId: 1,
        stopId: 20,
        stopName: '臺北車站',
      );
      expect(await visit(), isNull);
      expect(await visit(), isNull);
      final added = (await visit())!;
      await controller.addFavoriteStop(added, groupName: '通勤');

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'TW'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SizedBox()),
        ),
      );
      showAutoFavoritedSnackBar(
        tester.element(find.byType(Scaffold)),
        controller,
        added,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('臺北車站'), findsOneWidget);
      await tester.tap(find.text('復原'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      final saved = await StorageService().loadFavoriteGroups();
      expect(saved[group]!.single.sameAs(otherStop), isTrue);
      expect(saved['通勤']!.single.sameAs(added), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
