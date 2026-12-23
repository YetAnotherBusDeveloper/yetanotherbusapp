import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../core/app_motion.dart';
import '../core/street_tiles.dart';

/// Which part of the world a [StreetMap] shows, north up.
@immutable
class StreetCamera {
  const StreetCamera({
    required this.center,
    required this.zoom,
    required this.size,
  });

  /// As close as [maxZoom] while all of [points] keep the [padding].
  factory StreetCamera.fit(
    List<LatLng> points, {
    required Size size,
    EdgeInsets padding = EdgeInsets.zero,
    double maxZoom = 16.2,
  }) {
    var bounds = _world(points.first) & Size.zero;
    for (final point in points) {
      bounds = bounds.expandToInclude(_world(point) & Size.zero);
    }
    final free = Size(
      math.max(40, size.width - padding.horizontal),
      math.max(40, size.height - padding.vertical),
    );
    double zoomFor(double part, double space) =>
        part <= 0 ? maxZoom : math.log(space / part / _tile) / math.ln2;
    final zoom = [
      maxZoom,
      zoomFor(bounds.width, free.width),
      zoomFor(bounds.height, free.height),
    ].reduce(math.min).clamp(9.0, maxZoom);
    // The middle of what the padding leaves is not the middle of the map.
    final off = Offset(
      (padding.right - padding.left) / 2,
      (padding.bottom - padding.top) / 2,
    );
    return StreetCamera(
      center: _place(bounds.center + off / (_tile * math.pow(2, zoom))),
      zoom: zoom,
      size: size,
    );
  }

  final LatLng center;
  final double zoom;
  final Size size;

  static const _tile = 256.0;

  /// A place on a square world of the size 1.
  static Offset _world(LatLng point) {
    final latitude = point.latitude * math.pi / 180;
    return Offset(
      (point.longitude + 180) / 360,
      (1 - math.log(math.tan(latitude) + 1 / math.cos(latitude)) / math.pi) / 2,
    );
  }

  static LatLng _place(Offset world) {
    final n = math.pi * (1 - 2 * world.dy);
    return LatLng(
      math.atan((math.exp(n) - math.exp(-n)) / 2) * 180 / math.pi,
      world.dx * 360 - 180,
    );
  }

  double get _scale => _tile * math.pow(2, zoom);

  /// Where [point] is on the map.
  Offset project(LatLng point) =>
      (_world(point) - _world(center)) * _scale + size.center(Offset.zero);

  Rect get _view {
    final middle = _world(center);
    return Rect.fromCenter(
      center: middle,
      width: size.width / _scale,
      height: size.height / _scale,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StreetCamera &&
      other.center == center &&
      other.zoom == zoom &&
      other.size == size;

  @override
  int get hashCode => Object.hash(center, zoom, size);
}

/// The colours of the streets.
class StreetColors {
  const StreetColors({
    required this.land,
    required this.park,
    required this.water,
    required this.building,
    required this.street,
    required this.road,
    required this.highway,
    this.edge,
  });

  static const dark = StreetColors(
    land: Color(0xFF0D171B),
    park: Color(0xFF10241F),
    water: Color(0xFF103342),
    building: Color(0xFF152228),
    street: Color(0xFF26373F),
    road: Color(0xFF344A54),
    highway: Color(0xFF48626E),
  );
  static const light = StreetColors(
    land: Color(0xFFEDF2F1),
    park: Color(0xFFD2E9D5),
    water: Color(0xFFB4DDEA),
    building: Color(0xFFE0E8E7),
    street: Color(0xFFFFFFFF),
    road: Color(0xFFFFFFFF),
    highway: Color(0xFFFFFFFF),
    edge: Color(0xFFCFDAD9),
  );

  static StreetColors of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  final Color land;
  final Color park;
  final Color water;
  final Color building;
  final Color street;
  final Color road;
  final Color highway;

  /// Around white streets, which would be lost on a light ground.
  final Color? edge;
}

/// A still map of the streets around [focus], with [builder] drawing on top.
///
/// The streets become one picture, which costs nothing while the page around it
/// scrolls. Without a network there is an empty ground, and everything else
/// works the same.
class StreetMap extends StatefulWidget {
  const StreetMap({
    required this.focus,
    required this.builder,
    this.padding = EdgeInsets.zero,
    this.fade = 0,
    this.tiles,
    super.key,
  });

  /// The places that have to be seen.
  final List<LatLng> focus;
  final EdgeInsets padding;

  /// The height at the lower edge in which the ground disappears.
  final double fade;
  final StreetTiles? tiles;
  final Widget Function(BuildContext context, StreetCamera camera) builder;

  @override
  State<StreetMap> createState() => _StreetMapState();
}

class _StreetMapState extends State<StreetMap> {
  /// Where to look, once the streets there are drawn.
  StreetCamera? _camera;
  Brightness? _brightness;
  double _pixelRatio = 1;

  /// What is on the screen: a view and its streets, if there are any.
  StreetCamera? _shown;
  ui.Image? _image;
  int _request = 0;
  bool _complete = false;

  @override
  void didUpdateWidget(StreetMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Whatever was missing may be there by now.
    if (!_complete && _camera != null && oldWidget.focus != widget.focus) {
      unawaited(_draw());
    }
  }

  @override
  void dispose() {
    _request++;
    _image?.dispose();
    super.dispose();
  }

  /// Stays where it is while that still shows everything well, because a map
  /// that moves with every update is hard to look at.
  StreetCamera _cameraFor(Size size) {
    // On a small map there is little left inside the padding.
    final most = size.height * .56;
    final share = math.min(1.0, most / math.max(1, widget.padding.vertical));
    final padding = widget.padding.copyWith(
      top: widget.padding.top * share,
      bottom: widget.padding.bottom * share,
    );
    final next = StreetCamera.fit(widget.focus, size: size, padding: padding);
    final last = _camera;
    if (last == null || last.size != size || next.zoom - last.zoom > .8) {
      return next;
    }
    final free = (padding * .6).deflateRect(Offset.zero & size);
    return widget.focus.every((point) => free.contains(last.project(point)))
        ? last
        : next;
  }

  Future<void> _draw() async {
    final camera = _camera!;
    final request = ++_request;
    final tiles = widget.tiles ?? StreetTiles.instance;
    final colors = StreetColors.of(_brightness!);
    final zoom = math.min(camera.zoom.round(), StreetTiles.maxZoom);
    final count = math.pow(2, zoom).toInt();
    final view = camera._view;
    _complete = false;
    final loading = [
      for (
        var x = (view.left * count).floor();
        x <= (view.right * count).floor();
        x++
      )
        for (
          var y = (view.top * count).floor();
          y <= (view.bottom * count).floor();
          y++
        )
          tiles
              .load(zoom, x, y)
              .then<(Offset, StreetTile)?>(
                (tile) => (Offset(x / count, y / count), tile),
                onError: (Object _) => null,
              ),
    ];
    final loaded = (await Future.wait(loading)).nonNulls.toList();
    if (!mounted || request != _request) return;
    if (loaded.isEmpty) {
      setState(() => _show(camera, null));
      return;
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_pixelRatio);
    _paintStreets(
      canvas,
      camera,
      [
        for (final (origin, tile) in loaded)
          (
            (origin - StreetCamera._world(camera.center)) * camera._scale +
                camera.size.center(Offset.zero),
            camera._scale / count,
            tile,
          ),
      ],
      colors,
      widget.fade,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (camera.size.width * _pixelRatio).ceil(),
      (camera.size.height * _pixelRatio).ceil(),
    );
    picture.dispose();
    if (!mounted || request != _request) {
      image.dispose();
      return;
    }
    setState(() => _show(camera, image));
    _complete = loaded.length == loading.length;
  }

  void _show(StreetCamera camera, ui.Image? image) {
    final last = _image;
    _shown = camera;
    _image = image;
    // The old one is still fading out.
    if (last != null) Timer(const Duration(seconds: 1), last.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final camera = _cameraFor(constraints.biggest);
        if (camera != _camera ||
            brightness != _brightness ||
            pixelRatio != _pixelRatio) {
          _camera = camera;
          _brightness = brightness;
          _pixelRatio = pixelRatio;
          unawaited(_draw());
        }
        // The last view stays until the next one is ready, unless it no longer
        // fits. Before the first one, there is no reason to wait.
        final last = _shown;
        final shown =
            last == null || (_image == null || last.size != camera.size)
            ? camera
            : last;
        final image = shown == last ? _image : null;
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: AnimatedSwitcher(
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 420),
                ),
                child: image == null
                    ? const SizedBox.expand()
                    : RawImage(
                        key: ObjectKey(image),
                        image: image,
                        fit: BoxFit.fill,
                        width: shown.size.width,
                        height: shown.size.height,
                      ),
              ),
            ),
            KeyedSubtree(
              key: ValueKey(shown),
              child: widget.builder(context, shown),
            ),
          ],
        );
      },
    );
  }
}

void _paintStreets(
  Canvas canvas,
  StreetCamera camera,
  List<(Offset, double, StreetTile)> tiles,
  StreetColors colors,
  double fade,
) {
  final everything = Offset.zero & camera.size;
  canvas
    ..clipRect(everything)
    ..drawRect(everything, Paint()..color = colors.land);
  final closeness = math.pow(2, (camera.zoom - 15) * .75).toDouble();

  Path pathOf(StreetShape shape, {required bool closed}) {
    final path = Path();
    final near = everything.inflate(30);
    for (final (origin, size, tile) in tiles) {
      for (final points in tile[shape] ?? const <Float32List>[]) {
        var bounds = Rect.zero;
        final line = <Offset>[];
        for (var i = 0; i + 1 < points.length; i += 2) {
          final point = origin + Offset(points[i], points[i + 1]) * size;
          bounds = line.isEmpty
              ? point & Size.zero
              : bounds.expandToInclude(point & Size.zero);
          line.add(point);
        }
        // A straight road has no height, and so overlaps nothing.
        if (bounds.inflate(1).overlaps(near)) path.addPolygon(line, closed);
      }
    }
    return path;
  }

  final fill = Paint()..isAntiAlias = true;
  canvas
    ..drawPath(
      pathOf(StreetShape.park, closed: true),
      fill..color = colors.park,
    )
    ..drawPath(
      pathOf(StreetShape.water, closed: true),
      fill..color = colors.water,
    );
  if (camera.zoom > 14.2) {
    canvas.drawPath(
      pathOf(StreetShape.building, closed: true),
      fill..color = colors.building,
    );
  }

  final stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  canvas.drawPath(
    pathOf(StreetShape.stream, closed: false),
    stroke
      ..color = colors.water
      ..strokeWidth = math.max(1.4, 4 * closeness),
  );
  final streets = [
    if (camera.zoom > 13) (StreetShape.street, colors.street, 2.6 * closeness),
    (StreetShape.road, colors.road, math.max(1.6, 5.0 * closeness)),
    (StreetShape.highway, colors.highway, math.max(2.2, 8.0 * closeness)),
  ].map((it) => (pathOf(it.$1, closed: false), it.$2, it.$3)).toList();
  if (colors.edge case final edge?) {
    for (final (path, _, width) in streets) {
      canvas.drawPath(
        path,
        stroke
          ..color = edge
          ..strokeWidth = width + 1.6,
      );
    }
  }
  for (final (path, color, width) in streets) {
    canvas.drawPath(
      path,
      stroke
        ..color = color
        ..strokeWidth = width,
    );
  }

  if (fade <= 0) return;
  final height = camera.size.height;
  canvas.drawRect(
    everything,
    Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = ui.Gradient.linear(
        Offset(0, height - fade),
        Offset(0, height),
        const [Color(0xFF000000), Color(0x99000000), Color(0x00000000)],
        const [0, .45, 1],
      ),
  );
}
