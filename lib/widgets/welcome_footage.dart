import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:video_player/video_player.dart';

/// Taipei behind the welcome: by day in the light theme, and at night in the
/// dark one. It moves a little with the phone, as if seen through a window, and
/// ends in the colour of the page.
///
/// Both clips are by Timo Volz on Pexels, whose licence allows their use in
/// apps. They are loops without a sound.
/// https://www.pexels.com/video/time-lapse-of-day-cycle-in-taipei-10383216/
/// https://www.pexels.com/video/time-lapse-video-of-a-city-intersection-5544054/
class WelcomeFootage extends StatefulWidget {
  const WelcomeFootage({
    required this.end,
    required this.isPlaying,
    required this.moves,
    super.key,
  });

  /// Where on the screen nothing of it is left.
  final double Function() end;
  final bool isPlaying;

  /// Whether it may move at all. If not, there is a still picture.
  final bool moves;

  @override
  State<WelcomeFootage> createState() => _WelcomeFootageState();
}

class _WelcomeFootageState extends State<WelcomeFootage> {
  static const _size = Size(1296, 1800);

  /// How far it shifts to either side, in widths of the screen.
  static const _reach = .018;

  final _tilt = PhoneTilt();
  VideoPlayerController? _video;
  bool? _isNight;
  bool _isReady = false;

  static bool get _canPlay =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.macOS => true,
        _ => false,
      };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isNight = Theme.of(context).brightness == Brightness.dark;
    if (isNight == _isNight) return;
    _isNight = isNight;
    unawaited(_open());
  }

  @override
  void initState() {
    super.initState();
    _tilt.isActive = widget.moves && widget.isPlaying;
  }

  @override
  void didUpdateWidget(WelcomeFootage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _tilt.isActive = widget.moves && widget.isPlaying;
    if (oldWidget.moves != widget.moves) {
      unawaited(_open());
    } else if (oldWidget.isPlaying != widget.isPlaying && _isReady) {
      unawaited(widget.isPlaying ? _video!.play() : _video!.pause());
    }
  }

  @override
  void dispose() {
    _tilt.dispose();
    unawaited(_video?.dispose());
    super.dispose();
  }

  String get _name => _isNight! ? 'night' : 'day';

  Future<void> _open() async {
    final last = _video;
    _video = null;
    _isReady = false;
    unawaited(last?.dispose());
    if (!widget.moves || !_canPlay) return;
    final video = _video = VideoPlayerController.asset(
      'assets/welcome/$_name.mp4',
      // Somebody's music goes on.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    try {
      await video.initialize();
      if (!identical(video, _video)) return;
      await video.setVolume(0);
      await video.setLooping(true);
      if (!identical(video, _video)) return;
      if (widget.isPlaying) await video.play();
      if (mounted && identical(video, _video)) setState(() => _isReady = true);
    } catch (_) {
      // The picture is the first frame, and good enough on its own.
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = Theme.of(context).scaffoldBackgroundColor;
    final isNight = _isNight!;
    final top = MediaQuery.paddingOf(context).top;
    final video = _video;
    return LayoutBuilder(
      builder: (context, constraints) {
        final screen = constraints.biggest;
        // At night the spire would end behind the camera of the phone.
        final down = isNight ? top * .62 : 0.0;
        final rise = screen.height * .008;
        final width = math.max(
          screen.width * (isNight ? 1.16 : 1.075),
          (screen.height * .70 - down + rise * 2) * _size.aspectRatio,
        );
        final height = width / _size.aspectRatio;
        return ClipRect(
          child: Stack(
            children: [
              Positioned(
                left: (screen.width - width) * (isNight ? .52 : .5),
                top: down - rise,
                width: width,
                height: height,
                child: ExcludeSemantics(
                  child: ValueListenableBuilder(
                    valueListenable: _tilt,
                    builder: (context, tilt, child) => Transform.translate(
                      offset: Offset(
                        tilt.dx * screen.width * _reach,
                        tilt.dy * rise,
                      ),
                      child: child,
                    ),
                    child: RepaintBoundary(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.asset(
                            'assets/welcome/$_name.webp',
                            fit: BoxFit.fill,
                            gaplessPlayback: true,
                          ),
                          if (_isReady && video != null) VideoPlayer(video),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: CustomPaint(
                  painter: _EndPainter(page, widget.end, isNight ? down : 0),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Lets the footage end in the [page], and keeps the clock of the phone clear.
class _EndPainter extends CustomPainter {
  const _EndPainter(this.page, this.end, this.top);

  final Color page;
  final double Function() end;

  /// Where the footage starts.
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    void fade(double from, double to, List<double> strengths) {
      canvas.drawRect(
        all,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [
              for (var i = 0; i < strengths.length; i++)
                (from + (to - from) * i / (strengths.length - 1)) / size.height,
            ],
            colors: [
              for (final strength in strengths)
                page.withValues(alpha: strength),
            ],
          ).createShader(all),
      );
    }

    final last = end().clamp(1.0, size.height);
    // Eased, because a straight one shows where it starts.
    fade(last - size.height * .15, last, const [0, .09, .32, .64, .9, 1]);
    top > 0
        ? fade(top, top + 64, const [1, .82, .42, .12, 0])
        : fade(0, size.height * .10, const [.38, .2, 0]);
  }

  @override
  bool shouldRepaint(_EndPainter oldDelegate) => true;
}

/// How the phone is held compared to a moment ago, from -1 to 1 both ways. It
/// comes to rest in the middle, however the phone is held.
class PhoneTilt extends ValueNotifier<Offset> {
  PhoneTilt() : super(Offset.zero);

  /// The turn that moves things nearly all the way: about ten degrees.
  static const _full = .17;

  /// Seconds until a turn is mostly forgotten.
  static const _memory = 3.0;

  StreamSubscription<GyroscopeEvent>? _turns;
  Offset _turned = Offset.zero;
  DateTime? _last;

  static bool get _hasGyroscope =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  set isActive(bool value) {
    if (value == (_turns != null) || !_hasGyroscope) return;
    if (!value) {
      unawaited(_turns!.cancel());
      _turns = null;
      return;
    }
    _last = null;
    _turns = gyroscopeEventStream(samplingPeriod: SensorInterval.gameInterval)
        .listen(
          (turn) => follow(turn.x, turn.y, turn.timestamp),
          // Not every phone has one.
          onError: (Object _) {},
          cancelOnError: true,
        );
  }

  /// Takes the speeds of a turn around the width and the height of the phone,
  /// in radians per second.
  @visibleForTesting
  void follow(double x, double y, DateTime at) {
    final last = _last;
    _last = at;
    if (last == null) return;
    final seconds = (at.difference(last).inMicroseconds / 1e6).clamp(0.0, .1);
    // Turning the phone right around is no more than turning it a little.
    double less(double turn) => turn.clamp(-_full * 1.6, _full * 1.6);
    final turned =
        (_turned + Offset(y, x) * seconds) * math.exp(-seconds / _memory);
    _turned = Offset(less(turned.dx), less(turned.dy));
    double soft(double turn) {
      final power = math.exp(2 * turn / _full);
      return (power - 1) / (power + 1);
    }

    final next = Offset(soft(_turned.dx), soft(_turned.dy));
    // The hand is never quite still.
    value = Offset.lerp(value, next, 1 - math.exp(-seconds / .06))!;
  }

  @override
  void dispose() {
    unawaited(_turns?.cancel());
    super.dispose();
  }
}
