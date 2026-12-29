import 'dart:ui';

import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/widgets/night_city.dart';

void main() {
  test('a sign says that a bus arrives when its light does', () {
    final stop = NightCity.stops.first;
    var arrivals = 0;
    var before = stop.etaAt(0);
    for (var seconds = .02; seconds < 60; seconds += .02) {
      final eta = stop.etaAt(seconds);
      if (stop.secondsToBus(seconds) < .02) {
        arrivals++;
        expect(eta, 0, reason: 'a light is at the stop after ${seconds}s');
      }
      // It counts down one minute at a time, and only starts over once the bus
      // has left.
      if (eta > before) expect(before, 0, reason: 'after ${seconds}s');
      if (eta < before) expect(before ~/ 60 - eta ~/ 60, 1);
      before = eta;
    }
    expect(arrivals, greaterThan(5));
  });

  test('it can be painted from the first frame on, at any size', () {
    for (final size in const [Size(393, 852), Size(1440, 900), Size(8, 8)]) {
      for (final reach in const [0.0, .001, .4, 1.0]) {
        final recorder = PictureRecorder();
        final canvas = Canvas(recorder);
        final camera = NightCityCamera.gliding(
          hub: size.center(Offset.zero),
          unit: size.width / 5,
          seconds: 1,
        );
        NightCityPainter(
          seconds: const AlwaysStoppedAnimation(1),
          reach: AlwaysStoppedAnimation(reach),
          camera: (_) => camera,
        ).paint(canvas, size);
        CitySearchPainter(
          seconds: const AlwaysStoppedAnimation(1),
          found: AlwaysStoppedAnimation(reach),
          searching: true,
          camera: (_) => camera,
        ).paint(canvas, size);
        recorder.endRecording().dispose();
      }
    }
  });

  test('the camera looks at the hub, and far things are small', () {
    final camera = NightCityCamera.gliding(
      hub: const Offset(200, 400),
      unit: 80,
      seconds: 3,
    );
    expect(camera.project(Offset.zero), const Offset(200, 400));
    expect(camera.scaleOf(Offset.zero), closeTo(80, .001));
    const away = Offset(3, 6);
    expect(camera.scaleOf(away), lessThan(80));
    expect(camera.project(away).dy, lessThan(400));
    expect(camera.project(away, 1).dy, lessThan(camera.project(away).dy));
  });
}
