import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/snow_field.dart';
import 'package:taiwanbus_flutter/widgets/christmas_decorations.dart';

const _width = 400.0;
const _height = 700.0;

SnowField _field() => SnowField()..resize(_width, _height);

void _snowFor(SnowField field, double seconds) {
  for (var passed = 0.0; passed < seconds; passed += 1 / 30) {
    field.step(1 / 30);
  }
}

double _deepest(SnowField field) =>
    field.drift.reduce((a, b) => a > b ? a : b).toDouble();

int _columnAt(double x) => (x / SnowField.columnWidth).round();

void main() {
  group('drift', () {
    test('builds up as flakes land, and levels off', () {
      final field = _field();
      addTearDown(field.dispose);
      expect(field.driftVolume, 0);

      _snowFor(field, 60);
      final afterAMinute = field.driftVolume;
      expect(afterAMinute, greaterThan(field.drift.length * 2));

      _snowFor(field, 3600);
      expect(field.driftVolume, greaterThan(afterAMinute));
      expect(_deepest(field), lessThanOrEqualTo(SnowField.maxDepth));
      // Nearly full everywhere, not a few tall spikes.
      expect(
        field.driftVolume,
        greaterThan(field.drift.length * SnowField.maxDepth * .8),
      );
    });

    test('never holds a slope steeper than snow can', () {
      final field = _field();
      addTearDown(field.dispose);
      _snowFor(field, 240);

      for (var column = 0; column < field.drift.length - 1; column++) {
        expect(
          (field.drift[column] - field.drift[column + 1]).abs(),
          lessThan(3.5),
          reason: 'between columns $column and ${column + 1}',
        );
      }
    });

    test('is swept aside by a finger, towards where the finger goes', () {
      final field = _field();
      addTearDown(field.dispose);
      _snowFor(field, 600);
      final before = field.driftVolume;
      final underFinger = _columnAt(200);
      expect(field.drift[underFinger], greaterThan(8));
      final rightBefore = field.drift[_columnAt(200 + SnowField.brush + 8)];
      final leftBefore = field.drift[_columnAt(200 - SnowField.brush - 8)];

      // Dragged to the right along the bottom edge, ending at x = 200.
      field
        ..pointerAt(1, 190, _height - 2, Duration.zero)
        ..pointerAt(1, 200, _height - 2, const Duration(milliseconds: 16))
        ..step(1 / 60);

      expect(field.drift[underFinger], 0);
      expect(
        field.drift[_columnAt(200 + SnowField.brush + 8)],
        greaterThan(rightBefore),
      );
      expect(
        field.drift[_columnAt(200 - SnowField.brush - 8)],
        lessThanOrEqualTo(leftBefore),
      );
      expect(field.drift.every((depth) => depth >= 0), true);
      // Moved, not melted.
      expect(field.driftVolume, closeTo(before, before * .02));
    });

    test('slides back into shape after being heaped up', () {
      final field = _field();
      addTearDown(field.dispose);
      _snowFor(field, 600);
      field
        ..pointerAt(1, 190, _height - 2, Duration.zero)
        ..pointerAt(1, 200, _height - 2, const Duration(milliseconds: 16))
        ..step(1 / 60)
        ..pointerGone(1);

      _snowFor(field, 3);

      for (var column = 0; column < field.drift.length - 1; column++) {
        expect(
          (field.drift[column] - field.drift[column + 1]).abs(),
          lessThan(3.5),
          reason: 'between columns $column and ${column + 1}',
        );
      }
    });

    test('is left alone by a finger well above it', () {
      final field = _field();
      addTearDown(field.dispose);
      _snowFor(field, 600);
      final before = Float32List.fromList(field.drift);
      final flakesLanding = field.driftVolume;

      field
        ..pointerAt(1, 200, 300, Duration.zero)
        ..step(0);

      expect(field.drift, before);
      expect(field.driftVolume, flakesLanding);
    });

    test('outlives a change of height but not of width', () {
      final field = _field();
      addTearDown(field.dispose);
      _snowFor(field, 120);
      final volume = field.driftVolume;

      field.resize(_width, _height - 300);
      expect(field.driftVolume, volume);

      field.resize(_width + 200, _height);
      expect(field.driftVolume, 0);
    });

    test('can step after a zero-height first layout', () {
      final field = SnowField()..resize(_width, 0);
      addTearDown(field.dispose);
      expect(field.flakeCount, 0);

      field
        ..resize(_width, _height)
        ..step(1 / 30);
      expect(field.flakeCount, greaterThan(0));
      expect(field.drift, hasLength(_columnAt(_width) + 1));
    });

    test('keeps the drift unless the width changes while collapsed', () {
      final field = _field();
      addTearDown(field.dispose);
      _snowFor(field, 60);
      final volume = field.driftVolume;
      expect(volume, greaterThan(0));

      field
        ..resize(_width, 0)
        ..resize(_width, _height);
      expect(field.driftVolume, volume);

      const wider = _width + 200;
      field
        ..resize(wider, 0)
        ..resize(wider, _height);
      expect(field.drift, hasLength(_columnAt(wider) + 1));
      expect(field.driftVolume, 0);
    });
  });

  group('flakes', () {
    test('fall, and come back in at the top', () {
      final field = _field();
      addTearDown(field.dispose);
      final start = field.flakeAt(0).y;

      field.step(.5);
      expect(field.flakeAt(0).y, greaterThan(start));

      _snowFor(field, 120);
      for (var index = 0; index < field.flakeCount; index++) {
        expect(field.flakeAt(index).y, lessThan(_height));
      }
    });

    test('are pushed away from a finger and then fall on', () {
      final field = _field();
      addTearDown(field.dispose);
      final flake = field.flakeAt(3);
      // Just left of the flake, so it has to go right.
      field.pointerAt(1, flake.x - 10, flake.y + 6, Duration.zero);
      for (var frame = 0; frame < 12; frame++) {
        field.step(1 / 60);
      }
      final pushed = field.flakeAt(3);
      expect(pushed.x - flake.x, greaterThan(8));

      field.pointerGone(1);
      final released = field.flakeAt(3).y;
      _snowFor(field, 2);
      expect(field.flakeAt(3).y, greaterThan(released));
    });

    test('far from the finger take no notice', () {
      final calm = _field();
      final touched = _field();
      addTearDown(calm.dispose);
      addTearDown(touched.dispose);
      var far = -1;
      for (var index = 0; index < calm.flakeCount; index++) {
        final at = calm.flakeAt(index);
        if (at.x > 250 && at.y > 250 && at.y < 500) far = index;
      }
      expect(far, isNonNegative);

      touched.pointerAt(1, 20, 20, Duration.zero);
      calm.step(1 / 60);
      touched.step(1 / 60);

      expect(touched.flakeAt(far), calm.flakeAt(far));
    });

    test('thin out on a small box and stop at the most on a large one', () {
      final small = SnowField()..resize(200, 200);
      final large = SnowField()..resize(2000, 2000);
      addTearDown(small.dispose);
      addTearDown(large.dispose);

      expect(small.flakeCount, 4);
      final phone = _field();
      addTearDown(phone.dispose);
      expect(phone.flakeCount, inInclusiveRange(6, 12));
      expect(phone.crystals.length, phone.flakeCount * 12);
      expect(large.flakeCount, SnowField.maxFlakes);
    });
  });

  test('a frame of snow costs next to nothing', () {
    final field = SnowField()..resize(1920, 1080);
    addTearDown(field.dispose);
    field.pointerAt(1, 900, 1075, Duration.zero);
    _snowFor(field, 5);

    const frames = 20000;
    final watch = Stopwatch()..start();
    for (var frame = 0; frame < frames; frame++) {
      field.step(1 / 60);
    }
    final microsecondsAFrame = watch.elapsedMicroseconds / frames;
    // A 120 Hz frame is 8333 µs. Generous enough for a loaded CI machine.
    expect(microsecondsAFrame, lessThan(400));
    // ignore: avoid_print
    print('snow step: ${microsecondsAFrame.toStringAsFixed(1)} µs');
  });

  group('on a page', () {
    Future<int> pumpPage(
      WidgetTester tester, {
      bool reducedMotion = false,
    }) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reducedMotion),
            child: Scaffold(
              body: Stack(
                children: [
                  Center(
                    child: StatefulBuilder(
                      builder: (context, setState) => FilledButton(
                        onPressed: () => setState(() => taps++),
                        child: Text('tapped $taps'),
                      ),
                    ),
                  ),
                  const Positioned.fill(child: ChristmasSnowfall()),
                ],
              ),
            ),
          ),
        ),
      );
      return taps;
    }

    testWidgets('lets every touch through to what is under it', (tester) async {
      await pumpPage(tester);
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byType(FilledButton));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('tapped 1'), findsOneWidget);
    });

    testWidgets('stops asking for frames once it is gone', (tester) async {
      await pumpPage(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, true);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      // A touch after it has gone must find nobody listening.
      final gesture = await tester.startGesture(const Offset(100, 100));
      await gesture.moveBy(const Offset(40, 0));
      await gesture.up();
      await tester.pump();

      expect(tester.binding.hasScheduledFrame, false);
    });

    testWidgets('keeps still when motion is reduced', (tester) async {
      await pumpPage(tester, reducedMotion: true);
      await tester.pump();

      expect(tester.binding.hasScheduledFrame, false);
      expect(find.byType(ChristmasSnowfall), findsOneWidget);
    });

    testWidgets('stops while another page is in front', (tester) async {
      await pumpPage(tester);
      await tester.pump(const Duration(milliseconds: 100));

      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => const Scaffold(body: Text('over')),
            ),
          );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('over'), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, false);
    });
  });
}
