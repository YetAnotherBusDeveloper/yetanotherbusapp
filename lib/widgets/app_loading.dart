import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/app_motion.dart';

/// Runs [builder] with a value that goes from 0 to 1 over and over. With
/// Reduce Motion on it stands still at [still].
class _LoadingLoop extends StatefulWidget {
  const _LoadingLoop({
    required this.period,
    required this.still,
    required this.builder,
  });

  final Duration period;
  final double still;
  final Widget Function(BuildContext context, Animation<double> phase) builder;

  @override
  State<_LoadingLoop> createState() => _LoadingLoopState();
}

class _LoadingLoopState extends State<_LoadingLoop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: widget.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.isReduced(context)) {
      _phase
        ..stop()
        ..value = widget.still;
    } else if (!_phase.isAnimating) {
      _phase.repeat();
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ExcludeSemantics(child: widget.builder(context, _phase)),
  );
}

/// A piece of a route with light running from stop to stop, for waits whose
/// result has no fixed shape.
class AppLoadingIndicator extends StatelessWidget {
  const AppLoadingIndicator({this.width = 132, super.key});

  final double width;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: _LoadingLoop(
        period: const Duration(milliseconds: 1700),
        still: 0.5,
        builder: (context, phase) => CustomPaint(
          size: Size(width, 28),
          painter: _RouteLinePainter(
            phase: phase,
            track: colors.onSurface.withValues(alpha: 0.14),
            // Opaque, so that the line does not show through.
            stop: Color.alphaBlend(
              colors.onSurface.withValues(alpha: 0.26),
              colors.surface,
            ),
            light: colors.primary,
          ),
        ),
      ),
    );
  }
}

class _RouteLinePainter extends CustomPainter {
  _RouteLinePainter({
    required this.phase,
    required this.track,
    required this.stop,
    required this.light,
  }) : super(repaint: phase);

  static const _stops = 5;

  final Animation<double> phase;
  final Color track;
  final Color stop;
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 5.0;
    final y = size.height / 2;
    final left = radius + 5;
    final right = size.width - left;
    final length = right - left;
    // The light starts before the first stop and leaves after the last.
    final head =
        left +
        length * (-0.25 + 1.5 * Curves.easeInOutSine.transform(phase.value));
    final tail = length * 0.42;

    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(left, y),
      Offset(right, y),
      Paint()
        ..color = track
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
    final from = (head - tail).clamp(left, right);
    final to = head.clamp(left, right);
    if (to > from) {
      line.shader = LinearGradient(
        colors: [light.withValues(alpha: 0), light],
      ).createShader(Rect.fromLTRB(head - tail, y - 2, head, y + 2));
      canvas.drawLine(Offset(from, y), Offset(to, y), line);
    }

    for (var index = 0; index < _stops; index++) {
      final x = left + length * index / (_stops - 1);
      final behind = head - x;
      // Lights up as the light arrives, then fades slowly.
      final glow = behind < 0
          ? math.max(0.0, 1 + behind / 10)
          : math.max(0.0, 1 - behind / (length * 0.55));
      if (glow > 0) {
        canvas.drawCircle(
          Offset(x, y),
          radius + 5 * glow,
          Paint()..color = light.withValues(alpha: 0.22 * glow),
        );
      }
      canvas.drawCircle(
        Offset(x, y),
        radius + 1.2 * glow,
        Paint()..color = Color.lerp(stop, light, glow)!,
      );
    }
  }

  @override
  bool shouldRepaint(_RouteLinePainter old) =>
      old.track != track || old.stop != stop || old.light != light;
}

/// The shape of the list that is about to appear, with light passing over it.
/// The rows come in one after another and fade out towards the bottom.
class AppLoadingList extends StatelessWidget {
  const AppLoadingList({
    this.padding = const EdgeInsets.fromLTRB(24, 22, 24, 20),
    this.leadingSize = 58,
    this.rowHeight = 96,
    super.key,
  });

  final EdgeInsets padding;
  final double leadingSize;
  final double rowHeight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.duration(context, const Duration(milliseconds: 700)),
      builder: (context, entrance, _) => _LoadingLoop(
        period: const Duration(milliseconds: 1600),
        still: 0,
        builder: (context, phase) => CustomPaint(
          size: Size.infinite,
          painter: _LoadingListPainter(
            phase: phase,
            entrance: entrance,
            base: colors.onSurface.withValues(alpha: 0.09),
            light: Color.alphaBlend(
              colors.primary.withValues(alpha: 0.34),
              colors.onSurface.withValues(alpha: 0.09),
            ),
            padding: padding,
            leadingSize: leadingSize,
            rowHeight: rowHeight,
            direction: Directionality.of(context),
          ),
        ),
      ),
    );
  }
}

class _LoadingListPainter extends CustomPainter {
  _LoadingListPainter({
    required this.phase,
    required this.entrance,
    required this.base,
    required this.light,
    required this.padding,
    required this.leadingSize,
    required this.rowHeight,
    required this.direction,
  }) : super(repaint: phase);

  // Names of different lengths, as on a real route.
  static const _titles = [0.62, 0.44, 0.74, 0.52, 0.66, 0.40];
  static const _subtitles = [0.40, 0.58, 0.34, 0.46, 0.30, 0.50];

  final Animation<double> phase;
  final double entrance;
  final Color base;
  final Color light;
  final EdgeInsets padding;
  final double leadingSize;
  final double rowHeight;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final count = math.min(
      12,
      ((size.height - padding.vertical) / rowHeight).ceil(),
    );
    final band = math.max(size.width * 0.9, 260.0);
    // Runs diagonally, so that the rows light up one after another.
    final travel = size.width + size.height * 0.35 + band;
    final start = -band + travel * phase.value;
    final shimmer = Paint()
      ..shader = LinearGradient(
        colors: [base, light, base],
        stops: const [0, 0.5, 1],
        transform: const GradientRotation(0.35),
      ).createShader(Rect.fromLTWH(start, 0, band, band * 0.35));

    canvas.saveLayer(Offset.zero & size, Paint());
    for (var row = 0; row < count; row++) {
      final appear = Curves.easeOutCubic.transform(
        ((entrance * 1.6) - row * 0.1).clamp(0.0, 1.0),
      );
      if (appear == 0) continue;
      final top = padding.top + row * rowHeight + 10 * (1 - appear);
      final textLeft = padding.left + leadingSize + 18;
      final textWidth = math.max(0.0, size.width - padding.right - textLeft);
      final middle = top + leadingSize / 2;

      void bar(double y, double fraction, double height) {
        final rect = Rect.fromLTWH(
          textLeft,
          y,
          math.min(textWidth * fraction, 420 * fraction),
          height,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            direction == TextDirection.rtl
                ? Rect.fromLTWH(
                    size.width - rect.right,
                    rect.top,
                    rect.width,
                    rect.height,
                  )
                : rect,
            Radius.circular(height / 2),
          ),
          shimmer,
        );
      }

      final leadingX = padding.left + leadingSize / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(
              direction == TextDirection.rtl ? size.width - leadingX : leadingX,
              middle,
            ),
            width: leadingSize,
            height: leadingSize,
          ),
          Radius.circular(leadingSize * 0.32),
        ),
        shimmer,
      );
      bar(middle - 17, _titles[row % _titles.length], 16);
      bar(middle + 9, _subtitles[row % _subtitles.length], 11);
    }
    // Fades out: nobody knows yet how long the list is.
    canvas
      ..drawRect(
        Offset.zero & size,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: entrance.clamp(0.0, 1.0)),
              Colors.black.withValues(alpha: entrance.clamp(0.0, 1.0)),
              Colors.transparent,
            ],
            stops: const [0, 0.35, 1],
          ).createShader(Offset.zero & size),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_LoadingListPainter old) =>
      old.entrance != entrance ||
      old.base != base ||
      old.light != light ||
      old.padding != padding ||
      old.leadingSize != leadingSize ||
      old.rowHeight != rowHeight ||
      old.direction != direction;
}

/// Light running along a thin bar while the shown data is being renewed.
class AppLoadingBar extends StatelessWidget {
  const AppLoadingBar({this.height = 4, super.key});

  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: _LoadingLoop(
        period: const Duration(milliseconds: 1250),
        still: 0.6,
        builder: (context, phase) => CustomPaint(
          painter: _LoadingBarPainter(
            phase: phase,
            track: colors.secondaryContainer,
            light: colors.primary,
          ),
        ),
      ),
    );
  }
}

class _LoadingBarPainter extends CustomPainter {
  _LoadingBarPainter({
    required this.phase,
    required this.track,
    required this.light,
  }) : super(repaint: phase);

  final Animation<double> phase;
  final Color track;
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final area = Offset.zero & size;
    canvas
      ..clipRect(area)
      ..drawRect(area, Paint()..color = track);
    final tail = size.width * 0.45;
    final head =
        (size.width + tail) * Curves.easeInOutCubic.transform(phase.value);
    final glow = Rect.fromLTWH(head - tail, 0, tail, size.height);
    canvas.drawRRect(
      RRect.fromRectAndRadius(glow, Radius.circular(size.height / 2)),
      Paint()
        ..shader = LinearGradient(
          colors: [light.withValues(alpha: 0), light],
        ).createShader(glow),
    );
  }

  @override
  bool shouldRepaint(_LoadingBarPainter old) =>
      old.track != track || old.light != light;
}
