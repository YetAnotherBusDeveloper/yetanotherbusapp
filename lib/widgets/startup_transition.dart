import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/app_motion.dart';
import 'yabus_logo.dart';

/// One start of the app on an iPhone or iPad, where the logo of the launch
/// screen flies to its place on the first screen.
class StartupAnimation {
  /// Other platforms have no launch screen with the logo in this place.
  static StartupAnimation? forThisDevice() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
      ? StartupAnimation()
      : null;

  final _settled = Completer<void>();

  bool get isSettled => _settled.isCompleted;

  /// Completes when the first screen stands still. Whatever would interrupt
  /// it, such as starting an SDK on the thread that draws, waits for this.
  Future<void> get settled => _settled.future;

  /// Also called to skip the animation, for example when a widget opened the
  /// app on a page of its own.
  void finish() {
    if (!isSettled) _settled.complete();
  }
}

/// When things move, in seconds after the first frame.
abstract final class _Cue {
  /// iOS fades the launch screen out over 0.2 s, so nothing may move at first.
  static const hold = .15;
  static const backdrop = .25;
  static const flight = .44;
  static const panel = (start: .21, length: .40);
  static const bottomBar = (start: .27, length: .34);
  static const blocks = (start: .39, length: .32);
  static const letters = (start: .51, length: .22);
  static const actions = (start: .57, length: .20);
  static const homeSettled = .95;
  static const firstLaunchSettled = 2.1;
}

double _progress(double time, double start, double length, [Curve? curve]) =>
    (curve ?? Curves.linear).transform(((time - start) / length).clamp(0, 1));

/// What `LaunchScreen.storyboard` shows. It follows the system's appearance,
/// whatever the app's own theme is.
abstract final class _LaunchScreen {
  static Color background(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0xFF0F1416)
      : const Color(0xFFF5F7F2);

  static ({Rect rect, Color color}) logo(Size screen, Brightness brightness) =>
      (
        // The logo inside the 200 pt picture in the middle of the screen.
        rect: Rect.fromLTWH(
          screen.width / 2 - 71.85,
          screen.height / 2 - 69.53,
          153.63,
          142.69,
        ),
        color: brightness == Brightness.dark
            ? Colors.white
            : const Color(0xFF1C1B1D),
      );
}

/// Plays the arrival of [child]: the logo flies from the launch screen to the
/// [StartupLogoPlace] in [child], and each [StartupEntrance] comes in around
/// it. When the first launch is over, its bus flies on to the home screen.
///
/// Taps go through all the time. With Reduce Motion the launch screen only
/// fades into the first screen.
class StartupTransition extends StatefulWidget {
  const StartupTransition({
    required this.startup,
    required this.isFirstLaunch,
    required this.child,
    super.key,
  });

  final StartupAnimation startup;

  /// Whether [child] is the first launch instead of the home screen.
  final bool isFirstLaunch;
  final Widget child;

  /// Seconds into the arrival, or null once everything stands still.
  static Animation<double>? timeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Arrival>()?.time;

  /// The flying logo's box on the screen, for whoever moves along with it.
  /// Ask while painting, when the layout is done.
  static Rect? flyingLogoOf(BuildContext context) {
    final state = context.getInheritedWidgetOfExactType<_Arrival>()?.state;
    final box = state?.context.findRenderObject() as RenderBox?;
    return box == null ? null : state!._logoAt(box.size)?.rect;
  }

  @override
  State<StartupTransition> createState() => _StartupTransitionState();
}

class _StartupTransitionState extends State<StartupTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _time;
  late bool _playing = !widget.startup.isSettled;
  bool _reduced = false;
  _StartupLogoPlaceState? _place;

  /// Where the logo comes from, unless that is the launch screen.
  ({Rect rect, Color color})? _origin;

  @override
  void initState() {
    super.initState();
    _time = AnimationController.unbounded(vsync: this);
    if (!_playing) return;
    // The first tick then starts the clock, however long the first frame took.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _play(
        to: _reduced
            ? _Cue.hold + _Cue.backdrop
            : widget.isFirstLaunch
            ? _Cue.firstLaunchSettled
            : _Cue.homeSettled,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = AppMotion.isReduced(context);
  }

  @override
  void didUpdateWidget(StartupTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isFirstLaunch == widget.isFirstLaunch) return;
    // The screen that is leaving is still laid out here.
    final place = _place;
    final rect = place?.logoRectIn(context.findRenderObject());
    _time.stop();
    _playing = oldWidget.isFirstLaunch && !_reduced && rect != null;
    if (!_playing) return;
    _origin = (rect: rect!, color: place!.widget.color);
    _play(from: _Cue.hold, to: _Cue.homeSettled);
  }

  @override
  void dispose() {
    widget.startup.finish();
    _time.dispose();
    super.dispose();
  }

  /// Where the logo is on its way, and its colour.
  ({Rect rect, Color color})? _logoAt(
    Size size, [
    Brightness brightness = Brightness.light,
  ]) {
    final place = _place;
    final target = place?.logoRectIn(context.findRenderObject());
    if (place == null || target == null || !place._visible) return null;
    final origin = _origin ?? _LaunchScreen.logo(size, brightness);
    final flown = _progress(
      _time.value,
      _Cue.hold,
      _Cue.flight,
      Curves.easeInOutCubic,
    );
    return (
      rect: Rect.lerp(origin.rect, target, flown)!,
      color: place.widget.reveal == null
          ? Color.lerp(origin.color, place.widget.color, flown)!
          : origin.color,
    );
  }

  void _play({double from = 0, required double to}) {
    _time.value = from;
    unawaited(
      _time
          .animateTo(
            to,
            duration: Duration(milliseconds: ((to - from) * 1000).round()),
          )
          .then((_) {
            widget.startup.finish();
            if (mounted) setState(() => _playing = false);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _Arrival(
      state: this,
      time: _playing && !_reduced ? _time : null,
      child: ColoredBox(
        // Shows where the bottom bar has not arrived yet.
        color: _playing
            ? Theme.of(context).scaffoldBackgroundColor
            : Colors.transparent,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (_playing)
              IgnorePointer(
                child: CustomPaint(
                  painter: _FlyingLogoPainter(
                    this,
                    MediaQuery.platformBrightnessOf(context),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Arrival extends InheritedWidget {
  const _Arrival({
    required this.state,
    required this.time,
    required super.child,
  });

  final _StartupTransitionState state;
  final Animation<double>? time;

  @override
  bool updateShouldNotify(_Arrival oldWidget) => time != oldWidget.time;
}

/// Draws the launch screen, which fades away, and its logo on the way.
class _FlyingLogoPainter extends CustomPainter {
  _FlyingLogoPainter(this.state, this.brightness) : super(repaint: state._time);

  final _StartupTransitionState state;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final time = state._time.value;
    if (state._origin == null) {
      final fadeStart = state._reduced ? _Cue.hold : 0.0;
      final opacity = 1 - _progress(time, fadeStart, _Cue.backdrop);
      if (opacity > 0) {
        final background = _LaunchScreen.background(brightness);
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = background.withValues(alpha: opacity),
        );
      }
      if (state._reduced) {
        final logo = _LaunchScreen.logo(size, brightness);
        YabusLogo.paint(
          canvas,
          logo.rect,
          logo.color.withValues(alpha: opacity),
        );
        return;
      }
    }
    // Read while painting: layout is done, and the place may have moved.
    final logo = state._logoAt(size, brightness);
    if (logo == null) return;
    YabusLogo.paint(canvas, logo.rect, logo.color);
    final place = state._place!.widget;
    final reveal = place.reveal;
    if (reveal == null) return;
    canvas
      ..save()
      ..clipPath(reveal(size));
    YabusLogo.paint(canvas, logo.rect, place.color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlyingLogoPainter oldDelegate) => true;
}

/// Where a screen shows the logo. While [StartupTransition.timeOf] is not
/// null the flying logo is drawn here, so [child] must leave the space empty.
class StartupLogoPlace extends StatefulWidget {
  const StartupLogoPlace({
    required this.logoRect,
    required this.color,
    required this.child,
    this.reveal,
    super.key,
  });

  /// The logo's box in a [child] of the given size, or null once [child] draws
  /// the logo itself.
  final Rect? Function(Size size) logoRect;
  final Color color;

  /// The part of a full screen that [child] already shows. The logo has its
  /// [color] in there and that of the launch screen around it. Without this it
  /// changes from one to the other on its way.
  final Path Function(Size size)? reveal;
  final Widget child;

  @override
  State<StartupLogoPlace> createState() => _StartupLogoPlaceState();
}

class _StartupLogoPlaceState extends State<StartupLogoPlace> {
  _StartupTransitionState? _transition;

  /// False while the screen's tab is not the open one.
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _transition = context.dependOnInheritedWidgetOfExactType<_Arrival>()?.state;
    _transition?._place = this;
  }

  @override
  void dispose() {
    if (_transition?._place == this) _transition!._place = null;
    super.dispose();
  }

  Rect? logoRectIn(RenderObject? ancestor) {
    final box = context.findRenderObject() as RenderBox?;
    if (ancestor == null || box == null || !box.hasSize) return null;
    final rect = widget.logoRect(box.size);
    if (rect == null) return null;
    return MatrixUtils.transformRect(box.getTransformTo(ancestor), rect);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Lets a part of the first screen fade in from [offset] on a fresh start, and
/// does nothing at any other time. With [clock] it runs on that instead.
class StartupEntrance extends StatelessWidget {
  const StartupEntrance({
    required this.start,
    required this.length,
    required this.child,
    this.offset = Offset.zero,
    this.fades = true,
    this.clock,
    super.key,
  });

  /// The block of a page in this place, counted from the top.
  StartupEntrance.block(int order, {required this.child, super.key})
    : start = _Cue.blocks.start + .045 * math.min(order, 5),
      length = _Cue.blocks.length,
      offset = const Offset(0, 46),
      fades = true,
      clock = null;

  StartupEntrance.bottomBar({required this.child, super.key})
    : start = _Cue.bottomBar.start,
      length = _Cue.bottomBar.length,
      offset = const Offset(0, 120),
      fades = false,
      clock = null;

  /// The coloured ground of a header, which comes in from above.
  StartupEntrance.header({required this.child, super.key})
    : start = _Cue.panel.start,
      length = _Cue.panel.length,
      offset = const Offset(0, -80),
      fades = true,
      clock = null;

  /// The buttons of a title bar.
  static List<Widget> actions(List<Widget> actions) => [
    for (final action in actions)
      StartupEntrance(
        start: _Cue.actions.start,
        length: _Cue.actions.length,
        child: action,
      ),
  ];

  /// Seconds after the first frame.
  final double start;
  final double length;
  final Offset offset;
  final bool fades;
  final Animation<double>? clock;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final arrival = context.dependOnInheritedWidgetOfExactType<_Arrival>();
    if (arrival == null && clock == null) return child;
    // The same widgets stay in place afterwards, so [child] keeps its state.
    final progress =
        (clock ?? arrival!.time)?.drive(
          Animatable<double>.fromCallback(
            (time) => _progress(time, start, length, Curves.easeOutCubic),
          ),
        ) ??
        kAlwaysCompleteAnimation;
    return FadeTransition(
      opacity: fades ? progress : kAlwaysCompleteAnimation,
      child: AnimatedBuilder(
        animation: progress,
        child: child,
        builder: (context, child) => Transform.translate(
          offset: offset * (1 - progress.value),
          child: child,
        ),
      ),
    );
  }
}

/// The coloured area behind [child]. On a fresh start it comes up from below.
class StartupPanel extends StatelessWidget {
  const StartupPanel({required this.color, required this.child, super.key});

  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: color == null
        ? null
        : _PanelPainter(color!, StartupTransition.timeOf(context)),
    child: child,
  );
}

class _PanelPainter extends CustomPainter {
  _PanelPainter(this.color, this.time) : super(repaint: time);

  final Color color;
  final Animation<double>? time;

  @override
  void paint(Canvas canvas, Size size) {
    final time = this.time;
    // It also fills the space of the bottom bar, which is still on its way.
    final height = size.height + (time == null ? 0 : 120);
    final arrived = time == null
        ? 1.0
        : _progress(
            time.value,
            _Cue.panel.start,
            _Cue.panel.length,
            Curves.easeOutCubic,
          );
    canvas.drawRect(
      Rect.fromLTRB(0, height * (1 - arrived), size.width, height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_PanelPainter oldDelegate) =>
      color != oldDelegate.color || time != oldDelegate.time;
}

/// The app's name in the title bar. On a fresh start the launch logo becomes
/// its bus, and the letters slide out from behind it.
class StartupWordmark extends StatelessWidget {
  const StartupWordmark({required this.size, this.color, super.key});

  final Size size;

  /// Instead of the one of the text around.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? Theme.of(context).colorScheme.onSurface;
    Widget wordmark({String? label}) => SvgPicture.asset(
      'assets/branding/YABus-black.svg',
      width: size.width,
      height: size.height,
      semanticsLabel: label,
      excludeFromSemantics: label == null,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
    final arriving = StartupTransition.timeOf(context) != null;
    final scale = _scaleIn(size);
    return StartupLogoPlace(
      logoRect: _logoRect,
      color: color,
      child: Stack(
        children: [
          Opacity(
            opacity: arriving ? 0 : 1,
            alwaysIncludeSemantics: true,
            child: wordmark(label: 'YABus'),
          ),
          if (arriving)
            for (var letter = 0; letter < 5; letter++)
              StartupEntrance(
                start: _Cue.letters.start + .04 * (4 - letter),
                length: _Cue.letters.length,
                offset: Offset(44 * scale, 0),
                child: ClipPath(
                  clipper: _LetterClipper(letter),
                  child: wordmark(),
                ),
              ),
        ],
      ),
    );
  }

  /// `YABus-black.svg` ends with the logo at 0.24 of its own size.
  static const _artwork = Size(358, 79);

  static double _scaleIn(Size size) =>
      math.min(size.width / _artwork.width, size.height / _artwork.height);

  static Offset _originIn(Size size) =>
      (size - (_artwork * _scaleIn(size)) as Offset) / 2;

  static Rect _logoRect(Size size) {
    final scale = _scaleIn(size);
    return _originIn(size) + Offset(273 * scale, 0) &
        YabusLogo.size * (.24 * scale);
  }
}

/// Cuts one letter out of the name.
class _LetterClipper extends CustomClipper<Path> {
  const _LetterClipper(this.letter);

  final int letter;

  /// The gaps between the letters from top to bottom, in units of the artwork.
  static const _gaps = [
    [Offset(-4, -4), Offset(-4, 83)],
    [Offset(68.8, 0), Offset(34.4, 79)],
    [Offset(106, 0), Offset(106, 79)],
    [
      Offset(164, 0),
      Offset(159, 38),
      Offset(157, 41),
      Offset(163, 50),
      Offset(166.5, 59),
      Offset(166.5, 79),
    ],
    [
      Offset(217, 0),
      Offset(217, 51),
      Offset(219, 62.2),
      Offset(210.6, 67.2),
      Offset(207, 79),
    ],
    [Offset(270, 0), Offset(270, 79)],
  ];

  @override
  Path getClip(Size size) {
    final scale = StartupWordmark._scaleIn(size);
    final origin = StartupWordmark._originIn(size);
    return Path()..addPolygon([
      for (final point in _gaps[letter]) origin + point * scale,
      for (final point in _gaps[letter + 1].reversed) origin + point * scale,
    ], true);
  }

  @override
  bool shouldReclip(_LetterClipper oldClipper) => letter != oldClipper.letter;
}
