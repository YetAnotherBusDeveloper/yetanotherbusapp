import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:taiwanbus_flutter/core/street_tiles.dart';
import 'package:taiwanbus_flutter/widgets/street_map.dart';

/// Answers when told to.
class _Tiles extends StreetTiles {
  Completer<StreetTile> answer = Completer();

  @override
  Future<StreetTile> load(int zoom, int x, int y) => answer.future;
}

void main() {
  testWidgets('stays at one place until the next one is drawn', (tester) async {
    final tiles = _Tiles();
    late StreetCamera shown;
    Future<void> look(LatLng place) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 400,
            child: StreetMap(
              tiles: tiles,
              focus: [place],
              builder: (_, camera) {
                shown = camera;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
    Future<void> arrive() async {
      // Drawing a picture takes real time.
      await tester.runAsync(() async {
        tiles.answer.complete({
          StreetShape.road: [
            Float32List.fromList([0, 0, 1, 1]),
          ],
        });
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    const here = LatLng(24.11, 120.66);
    const there = LatLng(25.04, 121.51);
    await look(here);
    expect(shown.project(here).dx, closeTo(150, .1));
    expect(find.byType(RawImage), findsNothing);
    await arrive();
    expect(find.byType(RawImage), findsOneWidget);

    tiles.answer = Completer();
    await look(there);
    // Still the streets around the first place, and nothing blank.
    expect(shown.project(here).dx, closeTo(150, .1));
    expect(find.byType(RawImage), findsOneWidget);
    await arrive();
    expect(shown.project(there).dx, closeTo(150, .1));
    await tester.pump(const Duration(seconds: 1));
  });
}
