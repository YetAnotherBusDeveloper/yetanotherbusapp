import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'yabus_logo.dart';

/// A city at night, seen from the air. Its bus routes are lines of light with
/// buses racing along them.
///
/// The city stands on a plane with one unit per block, and the hub in the
/// middle. [NightCityCamera] turns places in it into points on the screen.
abstract final class NightCity {
  static const cyan = Color(0xFF2FE3F5);
  static const blue = Color(0xFF4C8DFF);
  static const amber = Color(0xFFFFB03A);
  static const red = Color(0xFFFF5A3C);
  static const sky = Color(0xFF01080C);
  static const haze = Color(0xFF06303C);

  static const routes = [
    CityRoute(cyan, [
      Offset(-10, 1),
      Offset(-1.6, 1),
      Offset(-1.6, 0),
      Offset(3, 0),
      Offset(3, -2),
      Offset(10, -2),
    ]),
    CityRoute(amber, [Offset(0, 11), Offset(0, -8)]),
    CityRoute(blue, [
      Offset(-6, -9),
      Offset(-6, -2),
      Offset(0, -2),
      Offset(0, 0),
      Offset(2, 0),
      Offset(2, 3),
      Offset(9, 3),
    ]),
  ];

  static const _busesPerRoute = 3;

  static double _speedOf(int route) => 1.5 + route * .22;

  /// How far along its route a bus is after [seconds].
  static double _travelled(int route, int bus, double seconds) {
    final length = routes[route].length;
    return (seconds * _speedOf(route) +
            bus * length / _busesPerRoute +
            route * 2.3) %
        length;
  }

  static const stops = [
    CityStop(0, 13.7, '307', 0),
    CityStop(2, 11, '262', 3),
    CityStop(1, 7.4, '672', 7),
  ];
}

/// A stop that a [NightCityPainter] marks with a beam of light.
class CityStop {
  const CityStop(this.route, this.distance, this.name, this.laterMinutes);

  final int route;

  /// Blocks from the start of the route.
  final double distance;
  final String name;

  /// Added to the minutes, so that not every stop shows the same.
  final int laterMinutes;

  /// Where the beam ends, in blocks above the ground.
  static const beam = .92;

  Offset get place => NightCity.routes[route].at(distance);

  /// Seconds until the next light gets here.
  double secondsToBus(double seconds) => _shortest(seconds, 1);

  /// Seconds since the last light was here.
  double secondsSinceBus(double seconds) => _shortest(seconds, -1);

  double _shortest(double seconds, int direction) {
    final length = NightCity.routes[route].length;
    var shortest = double.infinity;
    for (var bus = 0; bus < NightCity._busesPerRoute; bus++) {
      final ahead = distance - NightCity._travelled(route, bus, seconds);
      shortest = math.min(shortest, ahead * direction % length);
    }
    return shortest / NightCity._speedOf(route);
  }

  /// What a sign at the stop would show, in seconds of real time: the light
  /// arrives when the sign says so.
  int etaAt(double seconds) {
    final wait = secondsToBus(seconds);
    // It stays a moment.
    final minutes = wait < .35 || secondsSinceBus(seconds) < .9
        ? 0
        : wait < 2.4
        ? 1
        : 2;
    final shown = minutes + laterMinutes;
    return shown == 0 ? 0 : shown * 60 + 5;
  }
}

class CityRoute {
  const CityRoute(this.color, this.points);

  final Color color;

  /// Corners on the ground.
  final List<Offset> points;

  double get length {
    var sum = 0.0;
    for (var i = 1; i < points.length; i++) {
      sum += (points[i] - points[i - 1]).distance;
    }
    return sum;
  }

  /// Points along it, at most half a block apart, with all its corners.
  List<Offset> get trace => [
    points.first,
    for (var i = 1; i < points.length; i++)
      for (
        var piece = 1,
            count = ((points[i] - points[i - 1]).distance * 2).ceil();
        piece <= count;
        piece++
      )
        Offset.lerp(points[i - 1], points[i], piece / count)!,
  ];

  /// The place after [distance] blocks.
  Offset at(double distance) {
    var left = math.max(0.0, distance);
    for (var i = 1; i < points.length; i++) {
      final step = (points[i] - points[i - 1]).distance;
      if (left <= step) {
        return Offset.lerp(points[i - 1], points[i], left / step)!;
      }
      left -= step;
    }
    return points.last;
  }
}

class NightCityCamera {
  NightCityCamera({
    required this.hub,
    required double yaw,
    required double pitch,
    required this.distance,
    required this.focal,
  }) : _sinYaw = math.sin(yaw),
       _cosYaw = math.cos(yaw),
       _sinPitch = math.sin(pitch),
       _cosPitch = math.cos(pitch);

  /// A slow glide over the city, [seconds] into it. [unit] is the size of a
  /// block at the [hub].
  factory NightCityCamera.gliding({
    required Offset hub,
    required double unit,
    required double seconds,
  }) => NightCityCamera(
    hub: hub,
    yaw: .50 + .13 * math.sin(seconds * .21),
    pitch: .43 + .035 * math.sin(seconds * .17),
    distance: 10,
    focal: unit * 10,
  );

  /// Steeply from above, and closer once somebody is [found] at the hub.
  factory NightCityCamera.searching({
    required Offset hub,
    required double unit,
    required double seconds,
    required double found,
  }) => NightCityCamera(
    hub: hub,
    yaw: .42 + .16 * math.sin(seconds * .19),
    pitch: ui.lerpDouble(.80, .88, found)!,
    distance: 11,
    focal: unit * ui.lerpDouble(10, 12.6, found)!,
  );

  final Offset hub;
  final double distance;
  final double focal;
  final double _sinYaw;
  final double _cosYaw;
  final double _sinPitch;
  final double _cosPitch;

  double get scaleAtHub => focal / distance;

  double depthOf(Offset ground, [double height = 0]) =>
      distance +
      (ground.dx * _sinYaw + ground.dy * _cosYaw) * _cosPitch -
      height * _sinPitch;

  /// Pixels per block at a place.
  double scaleOf(Offset ground, [double height = 0]) =>
      focal / math.max(.6, depthOf(ground, height));

  Offset project(Offset ground, [double height = 0]) {
    final right = ground.dx * _cosYaw - ground.dy * _sinYaw;
    final away = ground.dx * _sinYaw + ground.dy * _cosYaw;
    final up = height * _cosPitch + away * _sinPitch;
    final scale = scaleOf(ground, height);
    return hub + Offset(right * scale, -up * scale);
  }
}

/// Coloured triangles that are drawn in one go. A skyline would otherwise need
/// more than a thousand draw calls in every frame.
class _Triangles {
  var _points = Float32List(1 << 14);
  var _colors = Int32List(1 << 13);
  var _count = 0;

  void _add(double x, double y, int color) {
    if (_count == _colors.length) {
      _points = Float32List(_points.length * 2)..setAll(0, _points);
      _colors = Int32List(_colors.length * 2)..setAll(0, _colors);
    }
    _points[_count * 2] = x;
    _points[_count * 2 + 1] = y;
    _colors[_count++] = color;
  }

  /// Four corners in the order around the shape, coloured in pairs.
  void quad(Offset a, Offset b, Offset c, Offset d, int ab, int cd) {
    _add(a.dx, a.dy, ab);
    _add(b.dx, b.dy, ab);
    _add(c.dx, c.dy, cd);
    _add(a.dx, a.dy, ab);
    _add(c.dx, c.dy, cd);
    _add(d.dx, d.dy, cd);
  }

  void line(Offset from, Offset to, double width, int color) {
    final along = to - from;
    if (along == Offset.zero) return;
    final side = Offset(-along.dy, along.dx) * (width / 2 / along.distance);
    quad(from - side, from + side, to + side, to - side, color, color);
  }

  /// A round light that fades out towards its edge.
  void glow(Offset center, double radius, Color color) {
    const sides = 20;
    final middle = color.toARGB32();
    final edge = color.withValues(alpha: 0).toARGB32();
    var from = center + Offset(radius, 0);
    for (var side = 1; side <= sides; side++) {
      final to =
          center + Offset.fromDirection(side / sides * math.pi * 2, radius);
      _add(center.dx, center.dy, middle);
      _add(from.dx, from.dy, edge);
      _add(to.dx, to.dy, edge);
      from = to;
    }
  }

  /// A line of light, bright in the middle and soft at its sides.
  void ribbon(
    List<Offset> points,
    Color color, {
    required double Function(int index) width,
    required double Function(int index) strength,
  }) {
    if (points.length < 2) return;
    final clear = color.withValues(alpha: 0).toARGB32();
    Offset? left;
    Offset? right;
    var before = 0;
    for (final (index, point) in points.indexed) {
      final along =
          points[math.min(index + 1, points.length - 1)] -
          points[math.max(index - 1, 0)];
      final length = math.max(along.distance, .001);
      final side = Offset(-along.dy, along.dx) * (width(index) / 2 / length);
      final light = color
          .withValues(alpha: strength(index).clamp(0, 1))
          .toARGB32();
      if (left != null && right != null) {
        final last = points[index - 1];
        for (final (from, to) in [
          (left, point - side),
          (right, point + side),
        ]) {
          _add(from.dx, from.dy, clear);
          _add(last.dx, last.dy, before);
          _add(point.dx, point.dy, light);
          _add(from.dx, from.dy, clear);
          _add(point.dx, point.dy, light);
          _add(to.dx, to.dy, clear);
        }
      }
      left = point - side;
      right = point + side;
      before = light;
    }
  }

  void draw(Canvas canvas, [BlendMode blendMode = BlendMode.srcOver]) {
    if (_count == 0) return;
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_points, 0, _count * 2),
      colors: Int32List.sublistView(_colors, 0, _count),
    );
    canvas.drawVertices(
      vertices,
      BlendMode.dst,
      Paint()..blendMode = blendMode,
    );
    vertices.dispose();
    _count = 0;
  }
}

class _Building {
  const _Building(this.rect, this.height, this.seed);

  final Rect rect;
  final double height;
  final int seed;
}

/// Draws the city. It comes to life from the hub outwards as [reach] grows from
/// 0 to 1: streets light up, then buildings rise and buses start.
class NightCityPainter extends CustomPainter {
  NightCityPainter({
    required this.seconds,
    required this.reach,
    required this.camera,
    this.showsStops = true,
  }) : super(repaint: Listenable.merge([seconds, reach]));

  final Animation<double> seconds;
  final Animation<double> reach;

  /// Read while painting, so it may depend on the layout around the picture.
  final NightCityCamera Function(Size size) camera;
  final bool showsStops;

  /// How far the light gets, in blocks from the hub.
  static const _edge = 15.0;

  /// Taipei 101 stands behind the hub.
  static const _tower = Offset(1.5, 4.5);

  static final List<_Building> _buildings = _plan();
  static final _traces = [for (final route in NightCity.routes) route.trace];

  /// Used again for every frame.
  static final _triangles = _Triangles();
  static final List<(Offset, double, int)> _lights = [
    for (var i = 0; i < 420; i++)
      () {
        final random = math.Random(i * 7919);
        final angle = random.nextDouble() * math.pi * 2;
        final distance = 5 + math.pow(random.nextDouble(), .7) * 26;
        return (
          Offset(math.cos(angle) * distance, math.sin(angle) * distance),
          .25 + random.nextDouble() * .75,
          random.nextInt(5),
        );
      }(),
  ];

  /// Low in front, so that nothing hides the hub, and tall behind it.
  static List<_Building> _plan() {
    final random = math.Random(24);
    final buildings = <_Building>[];
    for (var column = -7; column < 7; column++) {
      for (var row = -5; row < 9; row++) {
        final block = Offset(column + .5, row + .5);
        final behind = block.dx * .48 + block.dy * .88;
        if (block.distance > 8.4) continue;
        // The tower's own ground.
        if ((block - _tower).distance < .9) continue;
        final parts = random.nextInt(3) + 1;
        for (var part = 0; part < parts; part++) {
          final width = .22 + random.nextDouble() * .20;
          final depth = .22 + random.nextDouble() * .20;
          final x = column + .13 + random.nextDouble() * (.74 - width);
          final z = row + .13 + random.nextDouble() * (.74 - depth);
          final tall = behind > 1.4
              ? .35 + random.nextDouble() * (block.distance > 3.4 ? 1.5 : .7)
              : .08 + random.nextDouble() * .22;
          final rect = Rect.fromLTWH(x, z, width, depth);
          if (buildings.any((other) => other.rect.overlaps(rect))) continue;
          buildings.add(_Building(rect, tall, random.nextInt(1000)));
        }
      }
    }
    return buildings;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final time = seconds.value;
    final view = camera(size);
    final lit = reach.value.clamp(0.0, 1.0) * _edge;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    _paintSky(canvas, size, view);
    if (lit > 0) {
      _paintStreets(canvas, view, lit);
      _paintFarLights(canvas, view, lit, time);
      _addRoutes(view, lit);
      _addTraffic(view, lit, time);
      _triangles.draw(canvas, BlendMode.plus);
      _paintRipples(canvas, view, lit, time);
      _addBuildings(view, size, lit, time);
      _triangles.draw(canvas);
      _addRoofLights(view, lit, time);
      _triangles.draw(canvas, BlendMode.plus);
      if (showsStops) _paintStops(canvas, view, lit, time);
    }
    canvas.restore();
  }

  void _paintSky(Canvas canvas, Size size, NightCityCamera view) {
    final all = Offset.zero & size;
    // The glow of the city rises right behind the skyline.
    final glow = view.hub.dy - view.focal * .29;
    canvas
      ..drawRect(all, Paint()..color = NightCity.sky)
      ..drawRect(
        all,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, glow - view.focal * .30),
            Offset(0, glow + view.focal * .42),
            [
              NightCity.haze.withValues(alpha: 0),
              const Color(0xFF0B5164),
              NightCity.haze.withValues(alpha: .7),
              NightCity.haze.withValues(alpha: 0),
            ],
            const [0, .42, .60, 1],
          ),
      )
      ..drawRect(
        all,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(view.hub, size.width * .85, [
            NightCity.cyan.withValues(alpha: .20),
            NightCity.cyan.withValues(alpha: 0),
          ]),
      );
  }

  /// Streets in a few strengths, so that they fade out in the distance.
  void _paintStreets(Canvas canvas, NightCityCamera view, double lit) {
    const strengths = 6;
    final paths = List.generate(strengths, (_) => Path());
    void piece(Offset from, Offset to) {
      final middle = (from + to) / 2;
      final distance = middle.distance;
      if (distance > lit) return;
      final strength = ((1 - distance / 9.5) * strengths).floor();
      if (strength < 0) return;
      final a = view.project(from);
      final b = view.project(to);
      paths[math.min(strength, strengths - 1)]
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
    }

    for (var line = -9; line <= 9; line++) {
      for (var step = -9.0; step < 9; step += 1.5) {
        piece(
          Offset(line.toDouble(), step),
          Offset(line.toDouble(), step + 1.5),
        );
        piece(
          Offset(step, line.toDouble()),
          Offset(step + 1.5, line.toDouble()),
        );
      }
    }
    for (final (strength, path) in paths.indexed) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = NightCity.cyan.withValues(
            alpha: .035 + .15 * (strength + 1) / strengths,
          ),
      );
    }
  }

  void _paintFarLights(
    Canvas canvas,
    NightCityCamera view,
    double lit,
    double time,
  ) {
    if (lit < 5) return;
    final arrived = ((lit - 5) / (_edge - 5)).clamp(0.0, 1.0);
    const colors = [
      Color(0xFFFFD9A0),
      Color(0xFFFFB45E),
      Color(0xFFCFF8FF),
      Color(0xFF7FE9F7),
      Color(0xFFFFE9C9),
    ];
    for (final (index, color) in colors.indexed) {
      final points = <double>[];
      for (final (place, strength, kind) in _lights) {
        if (kind != index || strength < .45 && arrived < .6) continue;
        if (view.depthOf(place) < 6) continue;
        final at = view.project(place);
        points
          ..add(at.dx)
          ..add(at.dy);
      }
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.fromList(points),
        Paint()
          ..strokeWidth = index.isEven ? 1.7 : 1.3
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(
            alpha: arrived * (.55 + .12 * math.sin(time * 1.3 + index * 2)),
          ),
      );
    }
  }

  void _addRoutes(NightCityCamera view, double lit) {
    final end = lit * .62;
    for (final (index, trace) in _traces.indexed) {
      final color = NightCity.routes[index].color;
      final line = [for (final place in trace) view.project(place)];
      final scales = [
        for (final place in trace) view.scaleOf(place) / view.scaleAtHub,
      ];
      double strength(int i) {
        final share = trace[i].distance / end;
        if (share >= 1) return 0;
        return share < .55
            ? ui.lerpDouble(1, .55, share / .55)!
            : (1 - share) / .45 * .55;
      }

      _triangles
        ..ribbon(
          line,
          color,
          width: (i) => 20 * scales[i],
          strength: (i) => .30 * strength(i),
        )
        ..ribbon(
          line,
          color,
          width: (i) => math.max(2, 4.2 * scales[i]),
          strength: (i) => .95 * strength(i),
        );
    }
  }

  /// The buses on the routes, and cars on the two avenues: white lights that
  /// come, and red ones that go.
  void _addTraffic(NightCityCamera view, double lit, double time) {
    for (final (index, route) in NightCity.routes.indexed) {
      for (var bus = 0; bus < NightCity._busesPerRoute; bus++) {
        final head = NightCity._travelled(index, bus, time);
        _addStreak(
          view,
          (back) => route.at(head - back),
          color: route.color,
          tail: math.min(3, head),
          width: 7,
          lit: lit,
          isBus: true,
        );
      }
    }
    for (var car = 0; car < 30; car++) {
      final comes = car.isEven;
      final lane = (comes ? 1 : -1) * (.10 + (car % 3) * .055);
      final speed = 2.2 + (car * 37 % 11) * .12;
      final travelled = (time * speed + car * 12.117) % 19;
      final place = comes ? 10.5 - travelled : travelled - 8.5;
      final direction = comes ? 1.0 : -1.0;
      _addStreak(
        view,
        (back) => car % 4 < 2
            ? Offset(lane, place + back * direction)
            : Offset(place + back * direction, lane),
        color: comes ? const Color(0xFFCFF7FF) : NightCity.red,
        tail: .8,
        width: 3,
        lit: lit,
      );
    }
  }

  /// A light with the trail that it leaves behind.
  void _addStreak(
    NightCityCamera view,
    Offset Function(double back) at, {
    required Color color,
    required double tail,
    required double width,
    required double lit,
    bool isBus = false,
  }) {
    final head = at(0);
    final distance = head.distance;
    if (view.depthOf(head) < 1.2) return;
    final presence =
        (1 - distance / 10.5).clamp(0.0, 1.0) *
        ((lit - distance) / 2).clamp(0.0, 1.0);
    if (presence == 0) return;
    final scale = view.scaleOf(head) / view.scaleAtHub;
    final pieces = isBus ? 14 : 3;
    final trail = [
      for (var piece = 0; piece <= pieces; piece++)
        view.project(at(tail * piece / pieces)),
    ];
    double fading(int i) => math.pow(1 - i / pieces, 1.6).toDouble();
    if (isBus) {
      _triangles
        ..ribbon(
          trail,
          color,
          width: (i) => width * 3 * scale * (.5 + .5 * fading(i)),
          strength: (i) => .5 * presence * fading(i),
        )
        ..glow(trail.first, 24 * scale, color.withValues(alpha: .7 * presence));
    }
    _triangles.ribbon(
      trail,
      Color.lerp(color, Colors.white, isBus ? .55 : .25)!,
      width: (i) => width * scale * (.35 + .65 * fading(i)),
      strength: (i) => presence * fading(i),
    );
    if (isBus) {
      _triangles.glow(
        trail.first,
        6.5 * scale,
        Colors.white.withValues(alpha: presence),
      );
    }
  }

  /// Rings that run over the ground from the hub. The first one switches the
  /// city on.
  void _paintRipples(
    Canvas canvas,
    NightCityCamera view,
    double lit,
    double time,
  ) {
    void ring(double radius, double strength, double width) {
      if (radius <= 0 || strength <= 0) return;
      final path = Path();
      for (var step = 0; step <= 60; step++) {
        final angle = step / 60 * math.pi * 2;
        final at = view.project(
          Offset(math.cos(angle) * radius, math.sin(angle) * radius),
        );
        step == 0 ? path.moveTo(at.dx, at.dy) : path.lineTo(at.dx, at.dy);
      }
      for (final (extra, share) in const [(9.0, .16), (0.0, 1.0)]) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width + extra
            ..blendMode = BlendMode.plus
            ..color = NightCity.cyan.withValues(alpha: strength * share),
        );
      }
    }

    if (lit < _edge) {
      ring(math.min(lit, 7.5), .95 * (1 - lit / _edge), 2.4);
    } else {
      for (final offset in const [0.0, .5]) {
        final run = (time / 3.4 + offset) % 1;
        ring(run * 2.1, .55 * (1 - run) * math.min(1, run * 8), 1.4);
      }
    }
  }

  /// From 0 to 1 while a building shoots up, just behind the edge of the light.
  static double _grown(Offset place, double lit, [double length = 3.2]) =>
      Curves.easeOutCubic.transform(
        ((lit - place.distance - .4) / length).clamp(0, 1),
      );

  void _addBuildings(NightCityCamera view, Size size, double lit, double time) {
    final sorted = [
      for (final building in _buildings)
        (depth: view.depthOf(building.rect.center), building: building),
    ]..sort((a, b) => b.depth.compareTo(a.depth));
    final towerDepth = view.depthOf(_tower);
    var towerIsDone = false;
    for (final (:depth, :building) in sorted) {
      if (!towerIsDone && depth < towerDepth) {
        towerIsDone = true;
        _addTower(view, lit);
      }
      final rect = building.rect;
      final grown = _grown(rect.center, lit);
      if (grown == 0) continue;
      final height = building.height * grown;
      final fade = (1 - rect.center.distance / 9.4).clamp(0.0, 1.0);
      final corners = [
        rect.topLeft,
        rect.topRight,
        rect.bottomRight,
        rect.bottomLeft,
      ];
      final base = [for (final corner in corners) view.project(corner)];
      final roof = [for (final corner in corners) view.project(corner, height)];
      if (base.every((at) => at.dx < 0) ||
          base.every((at) => at.dx > size.width) ||
          roof.every((at) => at.dy > size.height)) {
        continue;
      }
      int shade(Color color, double strength) =>
          Color.lerp(NightCity.sky, color, fade * strength)!.toARGB32();
      for (var side = 0; side < 4; side++) {
        final next = (side + 1) % 4;
        if (!_facesCamera(base[side], base[next], roof[side])) continue;
        final bright = side.isEven ? 1.0 : .62;
        _triangles.quad(
          base[side],
          base[next],
          roof[next],
          roof[side],
          shade(const Color(0xFF06222B), bright),
          shade(const Color(0xFF15596A), bright * .85),
        );
        _addWindows(
          base[side],
          base[next],
          roof[next],
          roof[side],
          floors: (height / .085).floor(),
          seed: building.seed + side,
          strength: fade * grown,
          time: time,
        );
      }
      final top = shade(const Color(0xFF0E4453), .9);
      _triangles.quad(roof[0], roof[1], roof[2], roof[3], top, top);
      final rim = NightCity.cyan
          .withValues(alpha: .5 * fade * grown)
          .toARGB32();
      for (var side = 0; side < 4; side++) {
        _triangles.line(roof[side], roof[(side + 1) % 4], .9, rim);
      }
    }
  }

  /// Whether the wall over the line from [a] to [b] is one of those in front.
  static bool _facesCamera(Offset a, Offset b, Offset aboveA) =>
      (b.dx - a.dx) * (aboveA.dy - a.dy) - (b.dy - a.dy) * (aboveA.dx - a.dx) <
      0;

  static void _addWindows(
    Offset a,
    Offset b,
    Offset aboveB,
    Offset aboveA, {
    required int floors,
    required int seed,
    required double strength,
    required double time,
  }) {
    if (floors < 2) return;
    final columns = math.max(2, ((b - a).distance / 5).floor());
    Offset at(double across, double up) {
      final left = 1 - across;
      final below = 1 - up;
      return Offset(
        (a.dx * left + b.dx * across) * below +
            (aboveA.dx * left + aboveB.dx * across) * up,
        (a.dy * left + b.dy * across) * below +
            (aboveA.dy * left + aboveB.dy * across) * up,
      );
    }

    for (var floor = 0; floor < floors; floor++) {
      final low = (floor + .30) / floors;
      final high = (floor + .78) / floors;
      for (var column = 0; column < columns; column++) {
        final dice = (seed * 31 + floor * 17 + column * 57) % 100;
        if (dice > 42) continue;
        final left = (column + .28) / columns;
        final right = (column + .72) / columns;
        // City lights shimmer when they are seen from far away.
        final shimmer = .78 + .22 * math.sin(time * 1.7 + dice + floor);
        final color =
            (dice % 3 == 0 ? const Color(0xFFA8F3FF) : const Color(0xFFFFD08A))
                .withValues(alpha: strength * shimmer)
                .toARGB32();
        _triangles.quad(
          at(left, low),
          at(right, low),
          at(right, high),
          at(left, high),
          color,
          color,
        );
      }
    }
  }

  static const _towerHeight = 3.0;

  static void _addTower(NightCityCamera view, double lit) {
    final grown = _grown(_tower, lit, 4);
    if (grown == 0) return;
    List<Offset> square(double half, double up) => [
      for (final corner in const [
        Offset(-1, -1),
        Offset(1, -1),
        Offset(1, 1),
        Offset(-1, 1),
      ])
        view.project(_tower + corner * half, up * _towerHeight * grown),
    ];

    final edge = NightCity.cyan.withValues(alpha: .9 * grown).toARGB32();
    void part(double low, double high, double under, double over) {
      final base = square(under, low);
      final roof = square(over, high);
      for (var side = 0; side < 4; side++) {
        final next = (side + 1) % 4;
        if (!_facesCamera(base[side], base[next], roof[side])) continue;
        final color = side.isEven
            ? const Color(0xFF125465)
            : const Color(0xFF0B3845);
        _triangles
          ..quad(
            base[side],
            base[next],
            roof[next],
            roof[side],
            Color.lerp(color, NightCity.sky, .45)!.toARGB32(),
            color.toARGB32(),
          )
          // The light under each roof is what makes the tower stand out.
          ..line(roof[side], roof[next], 1.5, edge);
      }
    }

    part(0, .24, .24, .155);
    for (var floor = 0; floor < 8; floor++) {
      part(.24 + floor * .070, .31 + floor * .070, .125, .172);
    }
    part(.80, .85, .085, .085);
    part(.85, .88, .05, .05);
    _triangles.line(
      view.project(_tower, .88 * _towerHeight * grown),
      view.project(_tower, _towerHeight * grown),
      1.7,
      const Color(0xFFBDF6FF).toARGB32(),
    );
  }

  /// The red lights that warn planes, on the tower and on tall buildings.
  void _addRoofLights(NightCityCamera view, double lit, double time) {
    void light(Offset place, double height, double phase, double radius) {
      final grown = _grown(place, lit, 4);
      if (grown == 0) return;
      final blink = math.pow(math.sin(time * 1.6 + phase).abs(), 3);
      final strength = grown * (.35 + .65 * blink);
      final top = view.project(place, height * grown);
      _triangles
        ..glow(top, radius, NightCity.red.withValues(alpha: strength))
        ..glow(
          top,
          radius * .3,
          const Color(0xFFFFD0C4).withValues(alpha: strength),
        );
    }

    light(_tower, _towerHeight, 0, 12);
    for (final building in _buildings) {
      if (building.height < 1.45) continue;
      light(building.rect.center, building.height, building.seed * 1.0, 6);
    }
  }

  /// Beams over the stops, which flash when a bus arrives.
  void _paintStops(
    Canvas canvas,
    NightCityCamera view,
    double lit,
    double time,
  ) {
    for (final stop in NightCity.stops) {
      final place = stop.place;
      final shown = ((lit - place.distance - 1) / 2).clamp(0.0, 1.0);
      if (shown == 0) continue;
      final color = NightCity.routes[stop.route].color;
      final foot = view.project(place);
      final top = view.project(place, CityStop.beam * shown);
      // From 1 to 0 in the second after a bus got here.
      final flash = math.max(0.0, 1 - stop.secondsSinceBus(time));
      canvas.drawLine(
        foot,
        top,
        Paint()
          ..strokeWidth = 2
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(foot, top, [
            color.withValues(alpha: .95 * shown),
            color.withValues(alpha: .25 * shown),
          ]),
      );
      final scale = view.scaleOf(place) / view.scaleAtHub;
      for (final (radius, strength) in [
        (.09, .9),
        (.51 - .42 * flash, .9 * flash),
      ]) {
        if (strength <= 0) continue;
        canvas.drawPath(
          Path()..addPolygon([
            for (var step = 0; step < 24; step++)
              view.project(
                place +
                    Offset(
                          math.cos(step / 24 * math.pi * 2),
                          math.sin(step / 24 * math.pi * 2),
                        ) *
                        radius,
              ),
          ], true),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 * scale
            ..blendMode = BlendMode.plus
            ..color = Color.lerp(
              color,
              Colors.white,
              .4,
            )!.withValues(alpha: strength * shown),
        );
      }
    }
  }

  @override
  bool shouldRepaint(NightCityPainter oldDelegate) =>
      seconds != oldDelegate.seconds || reach != oldDelegate.reach;
}

/// Keeps its children above the [NightCity.stops], in that order, while the
/// city glides past below them.
class CityStopSigns extends StatelessWidget {
  const CityStopSigns({
    required this.seconds,
    required this.camera,
    required this.presence,
    required this.children,
    super.key,
  });

  final Animation<double> seconds;
  final NightCityCamera Function(Size size) camera;

  /// From 0 to 1 while the sign at an index pops up.
  final double Function(int index) presence;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Flow(delegate: _SignLayout(this), children: children);
}

class _SignLayout extends FlowDelegate {
  _SignLayout(this.signs) : super(repaint: signs.seconds);

  final CityStopSigns signs;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      constraints.loosen();

  @override
  void paintChildren(FlowPaintingContext context) {
    final view = signs.camera(context.size);
    for (var index = 0; index < context.childCount; index++) {
      final presence = signs.presence(index).clamp(0.0, 1.0);
      if (presence == 0) continue;
      final size = context.getChildSize(index)!;
      final top = view.project(NightCity.stops[index].place, CityStop.beam);
      final scale =
          (.7 + .3 * Curves.easeOutCubic.transform(presence)) *
          // Large text leaves little room for the city.
          (view.scaleAtHub / 72).clamp(.5, 1.0);
      // Stays on the screen, however the city turns.
      final left = (top.dx - size.width / 2).clamp(
        12.0,
        math.max(12.0, context.size.width - size.width - 12),
      );
      context.paintChild(
        index,
        opacity: presence,
        transform: Matrix4.identity()
          ..translateByDouble(
            left + size.width / 2 * (1 - scale),
            top.dy - size.height * scale,
            0,
            1,
          )
          ..scaleByDouble(scale, scale, 1, 1),
      );
    }
  }

  @override
  bool shouldRepaint(_SignLayout oldDelegate) => true;
}

/// Looks for somebody at the hub: a radar while [searching], then a dot with
/// the stops around it as [found] goes from 0 to 1.
class CitySearchPainter extends CustomPainter {
  CitySearchPainter({
    required this.seconds,
    required this.found,
    required this.searching,
    required this.camera,
  }) : super(repaint: Listenable.merge([seconds, found]));

  final Animation<double> seconds;
  final Animation<double> found;
  final bool searching;
  final NightCityCamera Function(Size size) camera;

  static const _stops = [
    Offset(1.7, 0),
    Offset(-1.6, .6),
    Offset(0, 2.1),
    Offset(-.5, -2),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final view = camera(size);
    final time = seconds.value;
    final close = found.value;
    if (searching) _paintRadar(canvas, view, time);
    for (final (index, stop) in _stops.indexed) {
      final shown = Curves.easeOutBack.transform(
        ((close - .25 - index * .11) / .4).clamp(0, 1),
      );
      if (shown > 0) _paintStop(canvas, view, stop, shown);
    }
    if (close > 0) {
      final here = view.project(Offset.zero);
      canvas
        ..drawCircle(
          here,
          26 * close,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(here, 26 * close, [
              NightCity.blue.withValues(alpha: .8),
              NightCity.blue.withValues(alpha: 0),
            ]),
        )
        ..drawCircle(here, 11 * close, Paint()..color = Colors.white)
        ..drawCircle(
          here,
          7.5 * close,
          Paint()..color = const Color(0xFF1F7AE0),
        );
    } else {
      _paintPin(canvas, view, time);
    }
  }

  void _paintRadar(Canvas canvas, NightCityCamera view, double time) {
    const slices = 30;
    const reach = 3.4;
    final front = time * 2.6;
    final hub = view.project(Offset.zero);
    Offset edge(double angle) =>
        view.project(Offset.fromDirection(angle, reach));
    int light(int slice) => NightCity.cyan
        .withValues(alpha: .5 * math.pow(1 - slice / slices, 2))
        .toARGB32();
    final triangles = NightCityPainter._triangles;
    for (var slice = 0; slice < slices; slice++) {
      final from = edge(front - slice * .055);
      final to = edge(front - (slice + 1) * .055);
      triangles
        .._add(hub.dx, hub.dy, light(slice))
        .._add(from.dx, from.dy, light(slice))
        .._add(to.dx, to.dy, light(slice + 1));
    }
    triangles
      ..line(
        hub,
        edge(front),
        2,
        NightCity.cyan.withValues(alpha: .9).toARGB32(),
      )
      ..draw(canvas, BlendMode.plus);
  }

  static void _paintStop(
    Canvas canvas,
    NightCityCamera view,
    Offset place,
    double shown,
  ) {
    final foot = view.project(place);
    final top = view.project(place, .62 * shown);
    canvas
      ..drawLine(
        foot,
        top,
        Paint()
          ..strokeWidth = 2
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(foot, top, [
            NightCity.cyan,
            NightCity.cyan.withValues(alpha: .3),
          ]),
      )
      ..drawCircle(
        top,
        24 * shown,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(top, 24 * shown, [
            NightCity.cyan.withValues(alpha: .5),
            NightCity.cyan.withValues(alpha: 0),
          ]),
      )
      ..drawCircle(top, 14 * shown, Paint()..color = NightCity.cyan)
      ..drawCircle(
        top,
        14 * shown,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white,
      );
    const width = 17.0;
    final box = Size(width, width / YabusLogo.size.aspectRatio) * shown;
    canvas
      ..save()
      ..translate(top.dx - box.width * .39, top.dy - box.height / 2)
      ..scale(box.width / YabusLogo.size.width)
      ..drawPath(YabusLogo.body, Paint()..color = NightCity.sky)
      ..restore();
  }

  static void _paintPin(Canvas canvas, NightCityCamera view, double time) {
    final foot = view.project(Offset.zero);
    final tip = foot - Offset(0, 10 + 4 * math.sin(time * 2.2));
    canvas.drawCircle(
      tip - const Offset(0, 22),
      46,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(tip - const Offset(0, 22), 46, [
          NightCity.cyan.withValues(alpha: .55),
          NightCity.cyan.withValues(alpha: 0),
        ]),
    );
    final pin = Path()
      ..moveTo(tip.dx, tip.dy)
      ..cubicTo(
        tip.dx - 5,
        tip.dy - 10,
        tip.dx - 17,
        tip.dy - 17,
        tip.dx - 17,
        tip.dy - 28,
      )
      ..arcToPoint(
        Offset(tip.dx + 17, tip.dy - 28),
        radius: const Radius.circular(17),
      )
      ..cubicTo(
        tip.dx + 17,
        tip.dy - 17,
        tip.dx + 5,
        tip.dy - 10,
        tip.dx,
        tip.dy,
      )
      ..close()
      // The hole in its middle.
      ..addOval(Rect.fromCircle(center: tip - const Offset(0, 28), radius: 6.5))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(pin, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(CitySearchPainter oldDelegate) =>
      searching != oldDelegate.searching ||
      seconds != oldDelegate.seconds ||
      found != oldDelegate.found;
}
