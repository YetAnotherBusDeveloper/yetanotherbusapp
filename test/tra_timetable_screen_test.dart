import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/transit_repository.dart';

import 'support/tra_timetable_fixture.dart';

Future<void> _swap(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('tra-swap')));
  await tester.pump();
}

TraLiveBoardEntry get _delay => TraLiveBoardEntry.fromJson({
  'train_no': '101',
  'station_id': 'A',
  'scheduled_departure': '26:00:00',
  'delay_minutes': 7,
});

const _error = 'Something went wrong. Please try again later.';
const _retained = 'Update failed; showing the previous data';

Future<void> _refresh(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Refresh'));
  await tester.pump();
}

void main() {
  testWidgets('a refresh failing before the OD request flags retained rows', (
    tester,
  ) async {
    final repo = await openRail(tester);
    repo.timetables.single.complete([train('101')]);
    repo.boards.single.complete([]);
    await tester.pumpAndSettle();

    final stations = repo.holdStations();
    await _refresh(tester);
    stations.completeError(Exception('stations unavailable'));
    await tester.pumpAndSettle();
    expect(repo.queries, hasLength(1));
    expect(find.text('101'), findsOneWidget);
    expect(find.text(_error), findsOneWidget);
    expect(find.text(_retained), findsOneWidget);

    await _refresh(tester);
    expect(repo.queries, hasLength(2));
    repo.timetables.last.complete([train('303')]);
    repo.boards.last.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('101'), findsNothing);
    expect(find.text('303'), findsOneWidget);
    expect(find.text(_error), findsNothing);
    expect(find.text(_retained), findsNothing);
  });

  testWidgets('a late station refresh error cannot taint a new direction', (
    tester,
  ) async {
    final repo = await openRail(tester);
    repo.timetables.single.complete([train('101')]);
    repo.boards.single.complete([]);
    await tester.pumpAndSettle();

    final stations = repo.holdStations();
    await _refresh(tester);
    await _swap(tester);
    repo.timetables.last.complete([train('303')]);
    repo.boards.last.complete([]);
    await tester.pump();
    stations.completeError(Exception('obsolete'));
    await tester.pumpAndSettle();
    expect(find.text('303'), findsOneWidget);
    expect(find.text('101'), findsNothing);
    expect(find.text(_retained), findsNothing);
    expect(find.text(_error), findsNothing);
  });

  testWidgets(
    'a failed refresh keeps the same timetable until retry succeeds',
    (tester) async {
      final repo = await openRail(tester);
      repo.timetables.single.complete([train('101')]);
      repo.boards.single.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('101'), findsOneWidget);

      await _refresh(tester);
      expect(repo.queries, hasLength(2));
      expect(repo.queries.last, repo.queries.first);
      repo.timetables.last.completeError(Exception('no response'));
      repo.boards.last.complete([_delay]);
      await tester.pumpAndSettle();
      expect(find.text(_error), findsOneWidget);
      expect(find.text('1 train left'), findsOneWidget);
      expect(find.text('101'), findsOneWidget);
      expect(find.textContaining('26:00'), findsOneWidget);
      expect(find.text('7 min late'), findsOneWidget);
      expect(find.text(_retained), findsOneWidget);
      expect(find.textContaining('There are no direct trains'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      await _refresh(tester);
      repo.timetables.last.complete([train('303')]);
      repo.boards.last.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('303'), findsOneWidget);
      expect(find.text('101'), findsNothing);
      expect(find.text(_error), findsNothing);
      expect(find.text(_retained), findsNothing);
    },
  );

  testWidgets('a failed date change cannot recover the previous service day', (
    tester,
  ) async {
    final repo = await openRail(tester);
    repo.timetables.single.complete([train('101', departure: '00:00')]);
    repo.boards.single.complete([]);
    await tester.pumpAndSettle();
    const toggle = ValueKey('tra-past-toggle');
    expect(find.byKey(toggle), findsOneWidget);

    await tester.tap(find.text("View tomorrow's trains"));
    await tester.pump();
    expect(repo.queries.last.$3, isNot(repo.queries.first.$3));
    repo.timetables.last.completeError(Exception('no response'));
    await tester.pumpAndSettle();
    expect(find.text(_error), findsOneWidget);
    expect(find.text(_retained), findsNothing);
    expect(find.byKey(toggle), findsNothing);
    expect(find.text('101'), findsNothing);
    expect(find.textContaining('There are no direct trains'), findsNothing);
  });

  testWidgets('swapping never labels the old train with the new direction', (
    tester,
  ) async {
    final repo = await openRail(tester);
    repo.timetables.single.complete([train('101')]);
    repo.boards.single.complete([_delay]);
    await tester.pumpAndSettle();
    expect(find.text('101'), findsOneWidget);
    expect(find.text('7 min late'), findsOneWidget);

    await _swap(tester);
    expect(repo.queries.last, ('B', 'A', repo.queries.first.$3));
    expect(find.text('101'), findsNothing);
    expect(find.text('7 min late'), findsNothing);
    expect(find.text('Searching...'), findsOneWidget);

    repo.timetables.last.completeError(Exception('no response'));
    repo.boards.last.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('101'), findsNothing);
    expect(find.textContaining('There are no direct trains'), findsNothing);
    expect(find.text('Searching...'), findsNothing);
    expect(find.text(_error), findsOneWidget);
    expect(find.text(_retained), findsNothing);
  });

  testWidgets('a new train number match does not inherit the old live board', (
    tester,
  ) async {
    final repo = await openRail(tester);
    repo.timetables.single.complete([train('101')]);
    repo.boards.single.complete([_delay]);
    await tester.pumpAndSettle();

    await _swap(tester);
    repo.timetables.last.complete([train('101')]);
    await tester.pump();
    expect(find.text('101'), findsOneWidget);
    expect(find.text('7 min late'), findsNothing);
    repo.boards.last.completeError(Exception('board unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('101'), findsOneWidget);
    expect(find.text('7 min late'), findsNothing);
  });

  testWidgets('late live data cannot fill a future service date', (
    tester,
  ) async {
    final repo = await openRail(tester);
    repo.timetables.single.complete([train('101', departure: '00:00')]);
    await tester.pump();
    await tester.tap(find.text("View tomorrow's trains"));
    await tester.pump();
    expect(repo.queries.last.$3, isNot(repo.queries.first.$3));
    expect(repo.boards, hasLength(1));

    repo.timetables.last.complete([train('101')]);
    repo.boards.single.complete([_delay]);
    await tester.pumpAndSettle();
    expect(find.text('101'), findsOneWidget);
    expect(find.text('7 min late'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('old success and failure cannot finish a later query', (
    tester,
  ) async {
    final repo = await openRail(tester);
    await _swap(tester);
    await _swap(tester);
    repo.timetables[0].complete([train('101')]);
    repo.timetables[1].completeError(Exception('obsolete'));
    repo.boards[0].complete([_delay]);
    repo.boards[1].complete([]);
    await tester.pump();
    expect(find.text('Searching...'), findsOneWidget);
    expect(find.text('101'), findsNothing);

    repo.timetables.last.complete([train('303')]);
    repo.boards.last.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('303'), findsOneWidget);
    expect(find.text('101'), findsNothing);
  });
}
