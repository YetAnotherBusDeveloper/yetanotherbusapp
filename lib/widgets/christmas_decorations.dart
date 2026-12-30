import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/snow_field.dart';
import '../l10n/app_localizations.dart';
import 'startup_transition.dart';

/// One home-level overlay for both layouts and all transit tabs. Neither the
/// snow nor the temporary notice takes space away from the page.
class WinterEffects extends StatelessWidget {
  const WinterEffects({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    if (controller.shouldShowWinterNotice &&
        ModalRoute.isCurrentOf(context) != false &&
        StartupTransition.timeOf(context) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted || ModalRoute.isCurrentOf(context) == false) {
          return;
        }
        _showNotice(context);
      });
    }
    return controller.winterSnowActive
        ? const Positioned.fill(child: ChristmasSnowfall())
        : const SizedBox.shrink();
  }

  void _showNotice(BuildContext context) {
    final controller = AppControllerScope.read(context);
    if (!controller.shouldShowWinterNotice) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        width: MediaQuery.sizeOf(context).width >= 600 ? 480 : null,
        duration: const Duration(seconds: 6),
        persist: MediaQuery.accessibleNavigationOf(context),
        content: Text(
          controller.christmasThemeActive
              ? l10n.christmasThemeEnabledMessage
              : l10n.winterSnowEnabledMessage,
        ),
        action: SnackBarAction(
          label: l10n.winterEffectsTurnOff,
          onPressed: () => unawaited(controller.turnOffWinterEffects()),
        ),
      ),
    );
    controller.markWinterNoticeShown();
  }
}

/// Falling snow that settles along the bottom edge and moves out of the way
/// of a finger. It only watches touches and never takes one, so the page
/// under it works as if it were not there.
///
/// Holds still when motion is reduced, and while anything is in front of the
/// page it falls on.
class ChristmasSnowfall extends StatefulWidget {
  const ChristmasSnowfall({super.key});

  @override
  State<ChristmasSnowfall> createState() => _ChristmasSnowfallState();
}

class _ChristmasSnowfallState extends State<ChristmasSnowfall>
    with SingleTickerProviderStateMixin {
  /// Falling snow reads as smooth at thirty frames a second. A finger gets
  /// every frame the display has.
  static const _calmFrame = Duration(microseconds: 33000);

  final _field = SnowField();
  late final Ticker _ticker = createTicker(_onTick);
  Duration _steppedAt = Duration.zero;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not worth a frame a tick while another page or a sheet is in front.
    final moves =
        !AppMotion.isReduced(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (moves && !_ticker.isActive) {
      _steppedAt = Duration.zero;
      _ticker.start();
    } else if (!moves && _ticker.isActive) {
      _ticker.stop();
      _field.pointerGone();
    }
  }

  void _onTick(Duration elapsed) {
    final since = elapsed - _steppedAt;
    if (since < _calmFrame && !_field.isLively) return;
    _steppedAt = elapsed;
    // A long gap is a stall, not a second of snowfall to catch up on.
    _field.step(
      math.min(since.inMicroseconds / Duration.microsecondsPerSecond, .05),
    );
  }

  void _onPointer(PointerEvent event) {
    if (!_ticker.isActive) return;
    if (event is PointerDownEvent ||
        event is PointerMoveEvent ||
        event is PointerHoverEvent) {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final at = box.globalToLocal(event.position);
      _field.pointerAt(event.pointer, at.dx, at.dy, event.timeStamp);
    } else if (event is PointerUpEvent ||
        event is PointerCancelEvent ||
        event is PointerRemovedEvent) {
      _field.pointerGone(event.pointer);
    }
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _ticker.dispose();
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              _field.resize(size.width, size.height);
              return CustomPaint(
                painter: _SnowPainter(
                  field: _field,
                  // White is lost on a light page, so the flakes turn to ice
                  // there.
                  flake: isDark ? Colors.white : const Color(0xFF8DB9DA),
                  drift: isDark
                      ? const Color(0xE6FFFFFF)
                      : const Color(0xF2F1F7FC),
                  fadesIn: _ticker.isActive,
                ),
                size: size,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SnowPainter extends CustomPainter {
  _SnowPainter({
    required this.field,
    required this.flake,
    required this.drift,
    required this.fadesIn,
  }) : super(repaint: field);

  final SnowField field;
  final Color flake;
  final Color drift;
  final bool fadesIn;

  // Kept between frames, so that painting allocates nothing.
  final _dot = Paint()..strokeCap = StrokeCap.round;
  final _arm = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 1.2;
  final _fill = Paint();
  final _crest = Paint()..strokeWidth = 1;
  final _outline = Path();
  var _crestPoints = Float32List(0);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || field.flakeCount == 0) return;
    final fade = fadesIn ? (field.seconds / .8).clamp(0.0, 1.0) : 1.0;
    if (fade == 0) return;

    for (var bucket = 0; bucket < SnowField.dotBuckets; bucket++) {
      _dot
        ..color = flake.withValues(alpha: SnowField.dotAlphas[bucket] * fade)
        ..strokeWidth = SnowField.dotDiameters[bucket];
      canvas.drawRawPoints(PointMode.points, field.dots[bucket], _dot);
    }
    _arm.color = flake.withValues(alpha: .8 * fade);
    canvas.drawRawPoints(PointMode.lines, field.crystals, _arm);

    final heights = field.drift;
    if (_crestPoints.length != heights.length * 2) {
      _crestPoints = Float32List(heights.length * 2);
    }
    _outline
      ..reset()
      ..moveTo(0, size.height);
    for (var column = 0; column < heights.length; column++) {
      final x = column * SnowField.columnWidth;
      final y = size.height - heights[column];
      _outline.lineTo(x, y);
      _crestPoints[column * 2] = x;
      _crestPoints[column * 2 + 1] = y;
    }
    _outline
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(_outline, _fill..color = drift);
    // A thin line of ice along the top keeps it apart from a white card.
    canvas.drawRawPoints(
      PointMode.polygon,
      _crestPoints,
      _crest..color = flake.withValues(alpha: .5),
    );
  }

  @override
  bool shouldRepaint(_SnowPainter oldDelegate) =>
      oldDelegate.field != field ||
      oldDelegate.flake != flake ||
      oldDelegate.drift != drift ||
      oldDelegate.fadesIn != fadesIn;
}
