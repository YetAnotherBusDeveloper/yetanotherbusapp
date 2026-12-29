import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/l10n/app_localizations.dart';
import 'package:taiwanbus_flutter/screens/favorite_groups_screen.dart';

void main() {
  Widget buildTestApp({required Widget child}) {
    return MaterialApp(
      locale: const Locale('zh', 'TW'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );
  }

  testWidgets('allows submitting favorite group dialog without typing a name', (
    tester,
  ) async {
    FavoriteGroupDraft? result;

    await tester.pumpWidget(
      buildTestApp(
        child: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showFavoriteGroupDialog(
                context,
                initialKind: FavoriteGroupKind.boarding,
                compatibleItemType: FavoriteItemType.boarding,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '新增'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.name, '站牌');
    expect(result!.kind, FavoriteGroupKind.boarding);
  });

  testWidgets('auto-increments default group name when name already exists', (
    tester,
  ) async {
    FavoriteGroupDraft? result;

    await tester.pumpWidget(
      buildTestApp(
        child: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showFavoriteGroupDialog(
                context,
                initialKind: FavoriteGroupKind.boarding,
                compatibleItemType: FavoriteItemType.boarding,
                existingGroupNames: const ['站牌', '站牌 2'],
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '新增'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.name, '站牌 3');
    expect(result!.kind, FavoriteGroupKind.boarding);
  });

  testWidgets('uses custom typed name when user enters one', (tester) async {
    FavoriteGroupDraft? result;

    await tester.pumpWidget(
      buildTestApp(
        child: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showFavoriteGroupDialog(
                context,
                initialKind: FavoriteGroupKind.route,
                compatibleItemType: FavoriteItemType.route,
                existingGroupNames: const ['路線'],
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '  上班  ');
    await tester.tap(find.widgetWithText(FilledButton, '新增'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.name, '上班');
    expect(result!.kind, FavoriteGroupKind.route);
  });
}
