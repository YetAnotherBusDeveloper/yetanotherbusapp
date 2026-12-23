import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../core/app_motion.dart';
import 'bus_approach.dart';
import 'nearby_station_picker.dart' show favoriteHeartColor;
import 'street_map.dart';

/// The map of the home screen: the bus on its way to the stop, or the stops
/// around the rider while there is nothing to wait for.
class ApproachMap extends StatefulWidget {
  const ApproachMap({
    required this.center,
    this.approach,
    this.bus,
    this.routeName = '',
    this.stop,
    this.me,
    this.places = const [],
    this.padding = EdgeInsets.zero,
    this.fade = 0,
    super.key,
  });

  /// What to show when there is nothing else.
  final LatLng center;
  final StopApproach? approach;
  final ApproachingBus? bus;
  final String routeName;

  /// The saved stop, for when there is no [approach] to it.
  final LatLng? stop;

  /// The rider.
  final LatLng? me;

  /// Stops that are not saved.
  final List<LatLng> places;
  final EdgeInsets padding;
  final double fade;

  @override
  State<ApproachMap> createState() => _ApproachMapState();
}

class _ApproachMapState extends State<ApproachMap>
    with TickerProviderStateMixin {
  /// The line runs from the bus to the stop.
  late final _drawing = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// The bus drives on to where it was seen last.
  late final _driving = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
    value: 1,
  );

  /// A ring around the bus for every new position.
  late final _ping = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    value: 1,
  );
  double? _busFrom;
  List<LatLng> _focus = const [];

  @override
  void initState() {
    super.initState();
    _focus = _placesToSee();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_drawing.value == 0 && !_drawing.isAnimating) _start(_drawing);
  }

  @override
  void didUpdateWidget(ApproachMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bus = widget.bus;
    final last = oldWidget.bus;
    final isSameWay = identical(oldWidget.approach, widget.approach);
    if (!isSameWay) {
      _busFrom = null;
      _start(_drawing);
      _start(_ping);
    } else if (!identical(bus, last) && bus != null) {
      // A bus never drives back. That was another one, or a wrong position.
      final from = last == null || last.id != bus.id ? null : _busAt(last);
      _busFrom = from != null && bus.at >= from && bus.at - from < 2500
          ? from
          : null;
      if (_busFrom != null) _start(_driving);
      _start(_ping);
    }
    _focus = _placesToSee();
  }

  @override
  void dispose() {
    _drawing.dispose();
    _driving.dispose();
    _ping.dispose();
    super.dispose();
  }

  void _start(AnimationController controller) {
    AppMotion.isReduced(context)
        ? controller.value = 1
        : unawaited(controller.forward(from: 0));
  }

  double _busAt(ApproachingBus bus) {
    final from = _busFrom;
    return from == null
        ? bus.at
        : ui.lerpDouble(
            from,
            bus.at,
            Curves.easeInOutCubic.transform(_driving.value),
          )!;
  }

  /// A bus further away than this would make the map too small to read.
  static const _farthest = 6000.0;

  bool get _showsBus {
    final (approach, bus) = (widget.approach, widget.bus);
    return approach != null &&
        bus != null &&
        approach.stopAt - bus.at < _farthest;
  }

  double get _start0 {
    final approach = widget.approach!;
    return _showsBus
        ? widget.bus!.at
        : math.max(approach.lastStretch, approach.stopAt - _farthest);
  }

  /// The stop that the bus left last, if it is near enough to be shown.
  ({double at, String name})? get _passed {
    if (!_showsBus) return null;
    final stop = widget.approach!.stopBefore(widget.bus!.at);
    return stop != null && widget.bus!.at - stop.at < 900 ? stop : null;
  }

  List<LatLng> _placesToSee() {
    final approach = widget.approach;
    if (approach == null) {
      return [widget.stop ?? widget.me ?? widget.center, ...widget.places];
    }
    final start = _passed?.at ?? _start0;
    final length = approach.stopAt - start;
    return [
      for (var part = 0; part <= 12; part++)
        approach.line.pointAtDistance(start + length * part / 12),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreetMap(
      focus: _focus,
      padding: widget.padding,
      fade: widget.fade,
      builder: (context, camera) => RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _ApproachPainter(
            this,
            camera,
            line: theme.brightness == Brightness.dark
                ? const Color(0xFF6FE3F5)
                : theme.colorScheme.primary,
            onLine: theme.brightness == Brightness.dark
                ? const Color(0xFF06262D)
                : theme.colorScheme.onPrimary,
            ground: StreetColors.of(theme.brightness).land,
            heart: favoriteHeartColor(theme.brightness),
            badge: theme.textTheme.titleMedium!,
          ),
        ),
      ),
    );
  }
}

class _ApproachPainter extends CustomPainter {
  _ApproachPainter(
    this.state,
    this.camera, {
    required this.line,
    required this.onLine,
    required this.ground,
    required this.heart,
    required this.badge,
  }) : widget = state.widget,
       super(
         repaint: Listenable.merge([
           state._drawing,
           state._driving,
           state._ping,
         ]),
       );

  final _ApproachMapState state;
  final ApproachMap widget;
  final StreetCamera camera;
  final Color line;
  final Color onLine;
  final Color ground;
  final Color heart;
  final TextStyle badge;

  late final ui.Path? _way = () {
    final approach = widget.approach;
    if (approach == null) return null;
    final path = ui.Path();
    for (final (index, point) in approach.line.points.indexed) {
      final place = camera.project(point);
      index == 0
          ? path.moveTo(place.dx, place.dy)
          : path.lineTo(place.dx, place.dy);
    }
    return path;
  }();

  /// The way between two distances, given in metres along the line.
  ui.Path _part(double from, double to) {
    final result = ui.Path();
    final way = _way!;
    final total = widget.approach!.line.totalLengthMeters;
    if (total <= 0 || to <= from) return result;
    for (final metric in way.computeMetrics()) {
      result.addPath(
        metric.extractPath(
          metric.length * from / total,
          metric.length * to / total,
        ),
        Offset.zero,
      );
    }
    return result;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    // The rider often stands at the stop, whose pin says more.
    if (widget.me case final me?) _paintMe(canvas, camera.project(me));
    if (widget.approach != null) {
      _paintWay(canvas, widget.approach!);
    } else {
      for (final (index, place) in widget.places.indexed) {
        final shown = Curves.easeOutBack.transform(
          ((state._drawing.value * 900 - 200 - index * 70) / 300).clamp(0, 1),
        );
        _paintStop(canvas, camera.project(place), 11 * shown, line);
      }
      if (widget.stop case final stop?) {
        _paintStop(canvas, camera.project(stop), 15, heart);
      }
    }
  }

  void _paintWay(Canvas canvas, StopApproach approach) {
    final drawn = Curves.easeInOutCubic.transform(state._drawing.value);
    final bus = state._showsBus ? widget.bus : null;
    final start = bus == null ? state._start0 : state._busAt(bus);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      _way!,
      stroke
        ..color = line.withValues(alpha: .22)
        ..strokeWidth = 5,
    );
    final ahead = _part(start, start + (approach.stopAt - start) * drawn);
    canvas
      ..drawPath(
        ahead,
        stroke
          ..color = line.withValues(alpha: .20)
          ..strokeWidth = 15,
      )
      ..drawPath(
        ahead,
        stroke
          ..color = line
          ..strokeWidth = 6,
      );
    var last = camera.project(approach.line.pointAtDistance(start));
    final end = camera.project(approach.stop);
    for (final (:at, name: _) in approach.stops) {
      if (at <= start || at >= approach.stopAt - 5) continue;
      if (at > start + (approach.stopAt - start) * drawn) break;
      final place = camera.project(approach.line.pointAtDistance(at));
      // Far away they would lie on top of each other.
      if ((place - last).distance < 20 || (place - end).distance < 24) continue;
      last = place;
      canvas
        ..drawCircle(place, 5.5, Paint()..color = line)
        ..drawCircle(place, 3, Paint()..color = ground);
    }
    _paintStop(canvas, end, 15, heart);
    final here = camera.project(approach.line.pointAtDistance(start));
    // Names keep away from the bus and its number, and from each other.
    final taken = [
      Rect.fromCircle(center: end, radius: 17),
      if (bus != null) ...[
        Rect.fromCircle(center: here, radius: 21),
        Rect.fromCenter(
          center: here - const Offset(0, 40),
          width: 24 + 13.0 * widget.routeName.length,
          height: 32,
        ),
      ],
    ];
    if (approach.stops.lastOrNull case final stop?) {
      _paintName(canvas, stop.name, end, taken, away: 33, strong: true);
    }
    if (bus != null) {
      if (state._passed case final stop?) {
        final place = camera.project(approach.line.pointAtDistance(stop.at));
        if ((place - here).distance > 26) {
          canvas
            ..drawCircle(place, 5.5, Paint()..color = line)
            ..drawCircle(place, 3, Paint()..color = ground);
          _paintName(canvas, stop.name, place, taken, away: 20);
        }
      }
      _paintBus(canvas, here);
    }
  }

  void _paintStop(Canvas canvas, Offset place, double radius, Color color) {
    if (radius <= 0) return;
    canvas
      ..drawCircle(
        place,
        radius * 1.55,
        Paint()..color = color.withValues(alpha: .24),
      )
      ..drawCircle(place, radius, Paint()..color = color);
    _paintIcon(
      canvas,
      color == heart
          ? Icons.favorite_rounded
          : Icons.directions_bus_filled_rounded,
      place,
      radius * 1.15,
      color == heart ? Colors.white : onLine,
    );
  }

  /// Below the [place], or else above or beside it, wherever nothing else is.
  /// The ground around the letters keeps streets from running through them.
  void _paintName(
    Canvas canvas,
    String name,
    Offset place,
    List<Rect> taken, {
    required double away,
    bool strong = false,
  }) {
    // What is in brackets only tells apart stops with the same name.
    final text = name.split(RegExp('[(（]')).first.trim();
    TextPainter painter({Paint? outline}) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: badge.fontFamily,
          fontFamilyFallback: badge.fontFamilyFallback,
          fontSize: strong ? 16 : 14,
          height: 1.2,
          fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
          foreground: outline,
          color: outline == null ? badge.color : null,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 170);
    final around = painter(
      outline: Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 5
        ..color = ground,
    );
    final beside = around.width / 2 + away - 6;
    Rect? box;
    for (final step in [
      Offset(0, away),
      Offset(0, -away),
      Offset(beside, 0),
      Offset(-beside, 0),
    ]) {
      final next = Rect.fromCenter(
        center: place + step,
        width: around.width,
        height: around.height,
      );
      // Near an edge it moves over instead of being cut off.
      final inside = next.shift(
        Offset(
          math.max(10 - next.left, 0) +
              math.min(camera.size.width - 10 - next.right, 0),
          0,
        ),
      );
      if (taken.any(inside.overlaps)) continue;
      box = inside;
      break;
    }
    if (box == null) {
      around.dispose();
      return;
    }
    taken.add(box);
    final at = box.topLeft;
    around
      ..paint(canvas, at)
      ..dispose();
    painter()
      ..paint(canvas, at)
      ..dispose();
  }

  void _paintMe(Canvas canvas, Offset place) {
    const blue = Color(0xFF2F7CF6);
    canvas
      ..drawCircle(place, 17, Paint()..color = blue.withValues(alpha: .22))
      ..drawCircle(place, 9, Paint()..color = Colors.white)
      ..drawCircle(place, 6.5, Paint()..color = blue);
  }

  void _paintBus(Canvas canvas, Offset place) {
    final ping = state._ping.value;
    if (ping < 1) {
      canvas.drawCircle(
        place,
        18 + 34 * Curves.easeOutCubic.transform(ping),
        Paint()..color = line.withValues(alpha: .42 * (1 - ping)),
      );
    }
    canvas
      ..drawCircle(
        place + const Offset(0, 3),
        19,
        Paint()
          ..color = const Color(0x66000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      )
      ..drawCircle(place, 19, Paint()..color = Colors.white);
    _paintIcon(
      canvas,
      Icons.directions_bus_filled_rounded,
      place,
      23,
      const Color(0xFF0B3A45),
    );

    if (widget.routeName.isEmpty) return;
    final text = TextPainter(
      text: TextSpan(
        text: widget.routeName,
        style: badge.copyWith(
          color: onLine,
          fontSize: 16,
          height: 1.15,
          fontWeight: FontWeight.w800,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 150);
    final box = Rect.fromCenter(
      center: place - const Offset(0, 40),
      width: text.width + 20,
      height: text.height + 9,
    );
    // Near an edge it moves over instead of being cut off.
    final inside = box.shift(
      Offset(
        math.max(8 - box.left, 0) +
            math.min(camera.size.width - 8 - box.right, 0),
        0,
      ),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(inside, const Radius.circular(10)),
      Paint()..color = line,
    );
    text
      ..paint(canvas, inside.topLeft + const Offset(10, 4.5))
      ..dispose();
  }

  void _paintIcon(
    Canvas canvas,
    IconData icon,
    Offset center,
    double size,
    Color color,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: size,
          height: 1,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter
      ..paint(canvas, center - painter.size.center(Offset.zero))
      ..dispose();
  }

  @override
  bool shouldRepaint(_ApproachPainter oldDelegate) => true;
}
