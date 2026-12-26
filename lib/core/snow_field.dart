import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Winter snow: flakes that fall, settle into a drift
/// along the bottom edge, and give way to a finger.
///
/// Everything lives in arrays sized once, and each step also writes out what
/// the painter draws, so that a frame allocates nothing and painting is a
/// handful of batched calls.
class SnowField extends ChangeNotifier {
  SnowField({int seed = 1225}) : _random = math.Random(seed) {
    for (var index = 0; index < maxFlakes; index++) {
      final depth = _random.nextDouble();
      final isCrystal = index % 6 == 5;
      _speed[index] = 22 + depth * 34;
      _radius[index] = isCrystal ? 3.6 + depth * 2.2 : 1.1 + depth * 1.9;
      _sway[index] = 6 + _random.nextDouble() * 12;
      _swaySpeed[index] = .35 + _random.nextDouble() * .5;
      _phase[index] = _random.nextDouble() * math.pi * 2;
      _bucket[index] = isCrystal
          ? crystalBucket
          : depth < 1 / 3
          ? 0
          : depth < 2 / 3
          ? 1
          : 2;
    }
  }

  static const maxFlakes = 72;

  /// Round flakes come in this many sizes, far to near. Drawing each size in
  /// one call is what the depth costs.
  static const dotBuckets = 3;
  static const crystalBucket = dotBuckets;
  static const dotDiameters = [2.8, 4.2, 5.6];
  static const dotAlphas = [.45, .65, .85];

  /// The drift is a row of heights, one every this many logical pixels.
  static const columnWidth = 4.0;

  /// Deep enough to notice, shallow enough to leave the page readable.
  static const maxDepth = 18.0;

  /// How far around a finger flakes are pushed away.
  static const reach = 64.0;

  /// The size of the hollow a finger leaves in the drift.
  static const brush = 22.0;

  static const _margin = 12.0;
  static const _steepest = 2.4;
  static const _depositKernel = [.1, .25, .3, .25, .1];

  final math.Random _random;

  final _speed = Float32List(maxFlakes);
  final _radius = Float32List(maxFlakes);
  final _sway = Float32List(maxFlakes);
  final _swaySpeed = Float32List(maxFlakes);
  final _phase = Float32List(maxFlakes);
  final _bucket = Uint8List(maxFlakes);
  final _slot = Uint16List(maxFlakes);

  final _x = Float32List(maxFlakes);
  final _y = Float32List(maxFlakes);
  final _vx = Float32List(maxFlakes);
  final _vy = Float32List(maxFlakes);

  double _width = 0;
  double _height = 0;
  int _count = 0;
  double _time = 0;
  Float32List _drift = Float32List(0);
  bool _driftMoving = false;

  int? _pointer;
  double _pointerX = 0;
  double _pointerY = 0;
  double _pointerVx = 0;
  double _pointerVy = 0;
  Duration _pointerAt = Duration.zero;
  double _livelyUntil = 0;

  /// Centres of the round flakes of each size, as x, y pairs.
  final List<Float32List> dots = List.filled(dotBuckets, Float32List(0));

  /// The arms of the six-pointed flakes, as pairs of points.
  Float32List crystals = Float32List(0);

  /// The top of the drift at each column, measured up from the bottom edge.
  Float32List get drift => _drift;

  int get flakeCount => _count;
  double get seconds => _time;

  /// True while a finger is on the snow or has just left it. Snow that is only
  /// falling can do with half the frames.
  bool get isLively => _pointer != null || _time < _livelyUntil;

  double get driftVolume {
    var sum = 0.0;
    for (final depth in _drift) {
      sum += depth;
    }
    return sum;
  }

  /// Where flake [index] is drawn.
  @visibleForTesting
  ({double x, double y}) flakeAt(int index) => (
    x:
        _x[index] +
        math.sin(_time * _swaySpeed[index] + _phase[index]) * _sway[index],
    y: _y[index].toDouble(),
  );

  /// Fits the snow to the box it falls in. The drift survives a change of
  /// height, such as the keyboard coming up, but not a change of width.
  void resize(double width, double height) {
    if (width == _width && height == _height) return;
    final wasEmpty = _width <= 0 || _height <= 0;
    final widthChanged = width != _width;
    _width = width;
    _height = height;
    // A collapsed window can reopen at this same width. Size the drift now,
    // even if the flakes have to wait for a nonzero height.
    if (widthChanged && width > 0) {
      _drift = Float32List((width / columnWidth).ceil() + 1);
      _driftMoving = false;
    }
    if (width <= 0 || height <= 0) {
      _count = 0;
      _layOutBuffers();
      return;
    }

    // About one flake for every patch the size of a list row.
    final count = (width * height / 11000).round().clamp(14, maxFlakes);
    for (var index = wasEmpty ? 0 : _count; index < count; index++) {
      _x[index] = _random.nextDouble() * width;
      _y[index] = _random.nextDouble() * height;
      _vx[index] = 0;
      _vy[index] = _speed[index];
    }
    _count = count;
    _layOutBuffers();
    _writeBuffers();
  }

  void _layOutBuffers() {
    final sizes = List.filled(dotBuckets + 1, 0);
    for (var index = 0; index < _count; index++) {
      _slot[index] = sizes[_bucket[index]]++;
    }
    for (var bucket = 0; bucket < dotBuckets; bucket++) {
      dots[bucket] = Float32List(sizes[bucket] * 2);
    }
    crystals = Float32List(sizes[crystalBucket] * 12);
  }

  /// A finger, or the mouse, is at [x], [y] in the box.
  void pointerAt(int pointer, double x, double y, Duration timeStamp) {
    if (_pointer == pointer) {
      final seconds =
          (timeStamp - _pointerAt).inMicroseconds /
          Duration.microsecondsPerSecond;
      if (seconds > 0) {
        _pointerVx = ((x - _pointerX) / seconds).clamp(-1500.0, 1500.0);
        _pointerVy = ((y - _pointerY) / seconds).clamp(-1500.0, 1500.0);
      }
    } else {
      _pointerVx = 0;
      _pointerVy = 0;
    }
    _pointer = pointer;
    _pointerX = x;
    _pointerY = y;
    _pointerAt = timeStamp;
    _livelyUntil = _time + .8;
  }

  void pointerGone([int? pointer]) {
    if (pointer != null && pointer != _pointer) return;
    _pointer = null;
  }

  /// Moves the snow on by [dt] seconds.
  void step(double dt) {
    if (_count == 0) return;
    _time += dt;
    final hasPointer = _pointer != null;
    // Flakes knocked aside drift back to their own fall.
    final ease = math.min(1.0, dt * 2.2);
    final columns = _drift.length;

    for (var index = 0; index < _count; index++) {
      var vx = _vx[index];
      var vy = _vy[index];
      vx -= vx * ease;
      vy += (_speed[index] - vy) * ease;

      if (hasPointer) {
        final dx = _x[index] - _pointerX;
        final dy = _y[index] - _pointerY;
        final distanceSquared = dx * dx + dy * dy;
        if (distanceSquared < reach * reach) {
          final distance = math.sqrt(distanceSquared);
          final force = 1 - distance / reach;
          if (distance > .01) {
            vx += dx / distance * 900 * force * dt;
            vy += dy / distance * 900 * force * dt;
          }
          // A moving finger also drags the air along.
          vx += _pointerVx * force * dt * 6;
          vy += _pointerVy * force * dt * 6;
        }
      }
      vx = vx.clamp(-600.0, 600.0);
      vy = vy.clamp(-600.0, 600.0);

      var x = _x[index] + vx * dt;
      final y = _y[index] + vy * dt;
      if (x < -_margin) {
        x += _width + _margin * 2;
      } else if (x > _width + _margin) {
        x -= _width + _margin * 2;
      }

      final drawnX =
          x +
          math.sin(_time * _swaySpeed[index] + _phase[index]) * _sway[index];
      final column = (drawnX / columnWidth).round().clamp(0, columns - 1);
      if (y >= _height - _drift[column]) {
        if (vy > 0) _settle(column, _radius[index]);
        _x[index] = _random.nextDouble() * _width;
        _y[index] = -_margin - _random.nextDouble() * 40;
        _vx[index] = 0;
        _vy[index] = _speed[index];
        continue;
      }
      _x[index] = x;
      _y[index] = y;
      _vx[index] = vx;
      _vy[index] = vy;
    }

    if (hasPointer) _sweep();
    if (_driftMoving) _slump();
    _writeBuffers();
    notifyListeners();
  }

  /// A landed flake becomes a little of the drift. The nearer the drift is to
  /// full, the less each one adds, so it levels off rather than stops dead.
  void _settle(int column, double radius) {
    final amount = math.min(radius, 3.0) * 5;
    for (var offset = -2; offset <= 2; offset++) {
      final at = column + offset;
      if (at < 0 || at >= _drift.length) continue;
      final room = 1 - _drift[at] / maxDepth;
      if (room <= 0) continue;
      _drift[at] += amount * _depositKernel[offset + 2] * room;
    }
    _driftMoving = true;
  }

  /// The finger scoops out whatever of the drift is inside its circle, and
  /// heaps it up beside the hollow, on the side it is moving towards.
  void _sweep() {
    final fingerHeight = _height - _pointerY;
    if (fingerHeight - brush > maxDepth * 1.5) return;
    final columns = _drift.length;
    final first = ((_pointerX - brush) / columnWidth).ceil();
    final last = ((_pointerX + brush) / columnWidth).floor();
    var scooped = 0.0;
    for (var column = math.max(first, 0); column <= last; column++) {
      if (column >= columns) break;
      final dx = column * columnWidth - _pointerX;
      final under = fingerHeight - math.sqrt(brush * brush - dx * dx);
      final allowed = under < 0 ? 0.0 : under;
      if (_drift[column] > allowed) {
        scooped += _drift[column] - allowed;
        _drift[column] = allowed;
      }
    }
    if (scooped <= 0) return;

    final rightShare = _pointerVx > 20
        ? 1.0
        : _pointerVx < -20
        ? 0.0
        : .5;
    _heap(last + 1, 1, scooped * rightShare);
    _heap(first - 1, -1, scooped * (1 - rightShare));
    _driftMoving = true;
  }

  /// Piles [amount] up from column [from] outwards, each column taking what
  /// it has room for, so that sweeping moves snow rather than melting it.
  void _heap(int from, int direction, double amount) {
    const ceiling = maxDepth * 1.6;
    // Snow pushed off the edge is gone.
    for (
      var at = from;
      amount > 0 && at >= 0 && at < _drift.length;
      at += direction
    ) {
      final taken = math.min(amount, ceiling - _drift[at]);
      if (taken <= 0) continue;
      _drift[at] += taken;
      amount -= taken;
    }
  }

  /// Lets any slope steeper than snow can hold slide down. A few passes a
  /// step, in alternating directions so that neither side is favoured.
  void _slump() {
    var moved = false;
    final last = _drift.length - 2;
    for (var pass = 0; pass < 4; pass++) {
      final forward = pass.isEven;
      for (var step = 0; step <= last; step++) {
        final column = forward ? step : last - step;
        final difference = _drift[column] - _drift[column + 1];
        final excess = difference.abs() - _steepest;
        if (excess <= .05) continue;
        final slide = excess * .5 * difference.sign;
        _drift[column] -= slide;
        _drift[column + 1] += slide;
        moved = true;
      }
    }
    // Slopes that pass can still zigzag. Wear down every lone tooth and fill
    // every lone notch from its two neighbours, which leaves the long slopes
    // and the hollows as they are.
    for (var column = 1; column <= last; column++) {
      final before = _drift[column] - _drift[column - 1];
      final after = _drift[column + 1] - _drift[column];
      if (before * after >= 0) continue;
      var shift = (after - before) * .15;
      if (shift > 0) {
        // A notch cannot take more than its lower neighbour has.
        final spare = math.min(_drift[column - 1], _drift[column + 1]) * 2;
        if (shift > spare) shift = spare;
      }
      if (shift.abs() <= .05) continue;
      _drift[column] += shift;
      _drift[column - 1] -= shift / 2;
      _drift[column + 1] -= shift / 2;
      moved = true;
    }
    _driftMoving = moved;
  }

  void _writeBuffers() {
    for (var index = 0; index < _count; index++) {
      final x =
          _x[index] +
          math.sin(_time * _swaySpeed[index] + _phase[index]) * _sway[index];
      final y = _y[index];
      final bucket = _bucket[index];
      if (bucket != crystalBucket) {
        final at = _slot[index] * 2;
        dots[bucket][at] = x;
        dots[bucket][at + 1] = y;
        continue;
      }
      final turn = _time * .25 * (index.isEven ? 1 : -1) + _phase[index];
      var at = _slot[index] * 12;
      for (var spoke = 0; spoke < 3; spoke++) {
        final angle = turn + spoke * math.pi / 3;
        final reachX = math.cos(angle) * _radius[index];
        final reachY = math.sin(angle) * _radius[index];
        crystals[at++] = x - reachX;
        crystals[at++] = y - reachY;
        crystals[at++] = x + reachX;
        crystals[at++] = y + reachY;
      }
    }
  }
}
