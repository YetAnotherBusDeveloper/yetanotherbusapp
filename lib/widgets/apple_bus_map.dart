import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;

import 'platform_map_provider.dart';

/// The existing marker, path and camera models are plain data. No Google
/// platform view, SDK calls, or location manager are needed for this map.
class AppleBusMapController {
  AppleBusMapController._(this._send);

  final void Function(String, Object?) _send;

  void move(gmaps.LatLng center, {double? zoom}) => _send('move', {
    'lat': center.latitude,
    'lon': center.longitude,
    'zoom': ?zoom,
  });

  void fit(gmaps.LatLngBounds bounds, double padding) => _send('fit', {
    'south': bounds.southwest.latitude,
    'west': bounds.southwest.longitude,
    'north': bounds.northeast.latitude,
    'east': bounds.northeast.longitude,
    'padding': padding,
  });

  void turnNorth() => _send('north', null);
}

/// A single MKMapView owns the projection, gestures, moving annotations and
/// polylines. Only bus data changes cross the channel, never a second camera.
class AppleBusMap extends StatefulWidget {
  const AppleBusMap({
    super.key,
    required this.initialPosition,
    required this.markers,
    required this.polylines,
    required this.onCreated,
    required this.onUnavailable,
    required this.onTap,
    required this.onCameraMove,
    this.onCameraIdle,
    this.onGesture,
  });

  static const viewType = 'tw.avianjay.taiwanbus.flutter/apple_bus_map';
  final gmaps.CameraPosition initialPosition;
  final Set<gmaps.Marker> markers;
  final Set<gmaps.Polyline> polylines;
  final ValueChanged<AppleBusMapController> onCreated;
  final VoidCallback onUnavailable;
  final VoidCallback onTap;
  final ValueChanged<gmaps.CameraPosition> onCameraMove;
  final ValueChanged<gmaps.LatLngBounds>? onCameraIdle;
  final VoidCallback? onGesture;

  @override
  State<AppleBusMap> createState() => _AppleBusMapState();
}

class _AppleBusMapState extends State<AppleBusMap> {
  static const _probe = MethodChannel(AppleBusMap.viewType);
  MethodChannel? _channel;
  bool _available = false;
  bool _failed = false;
  Timer? _deadline;
  Map<String, gmaps.Marker> _markers = {};
  Set<gmaps.Polyline> _lines = const {};
  Brightness? _brightness;

  @override
  void initState() {
    super.initState();
    _deadline = Timer(const Duration(seconds: 5), _fallback);
    unawaited(_checkHost());
  }

  Future<void> _checkHost() async {
    try {
      // Never request an unregistered platform view (e.g. an older runner).
      final supported = await _probe.invokeMethod<bool>('available');
      if (!mounted || _failed) return;
      if (supported != true) return _fallback();
      setState(() => _available = true);
    } on Exception {
      _fallback();
    }
  }

  void _fallback() {
    if (!mounted || _failed) return;
    _failed = true;
    _deadline?.cancel();
    _channel?.setMethodCallHandler(null);
    _channel = null;
    widget.onUnavailable();
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  void _send(String method, Object? arguments) {
    final channel = _channel;
    if (channel == null) return;
    unawaited(
      channel.invokeMethod<void>(method, arguments).catchError((Object _) {
        if (identical(channel, _channel)) _fallback();
      }),
    );
  }

  void _created(int id) {
    if (!mounted || _failed) return;
    _deadline?.cancel();
    _channel = MethodChannel('${AppleBusMap.viewType}/$id')
      ..setMethodCallHandler(_handleCall);
    _sync();
    final controller = AppleBusMapController._(_send);
    final initial = widget.initialPosition;
    controller.move(initial.target, zoom: initial.zoom);
    widget.onCreated(controller);
  }

  Future<void> _handleCall(MethodCall call) async {
    if (!mounted || _failed) return;
    switch (call.method) {
      case 'tap':
        widget.onTap();
      case 'marker':
        _markers[call.arguments]?.onTap?.call();
      case 'gesture':
        widget.onGesture?.call();
      case 'camera':
        final args = (call.arguments as Map).cast<String, num>();
        double get(String key) => args[key]!.toDouble();
        widget.onCameraMove(
          gmaps.CameraPosition(
            target: gmaps.LatLng(get('lat'), get('lon')),
            bearing: get('heading'),
            zoom: get('zoom'),
          ),
        );
        if (args.containsKey('north')) {
          widget.onCameraIdle?.call(
            gmaps.LatLngBounds(
              southwest: gmaps.LatLng(get('south'), get('west')),
              northeast: gmaps.LatLng(get('north'), get('east')),
            ),
          );
        }
      case 'unavailable':
        _fallback();
    }
  }

  @override
  void didUpdateWidget(AppleBusMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  void _sync() {
    if (_channel == null) return;
    final next = {
      for (final marker in widget.markers)
        if (marker.visible) marker.markerId.value: marker,
    };
    final images = Map<gmaps.BytesMapBitmap, int>.identity();
    int imageIndex(gmaps.BitmapDescriptor? icon) => icon is gmaps.BytesMapBitmap
        ? images.putIfAbsent(icon, () => images.length)
        : -1;
    final updates = <Map<String, Object?>>[];
    for (final entry in next.entries) {
      final id = entry.key;
      if (id.startsWith('bus-heading:')) continue;
      final marker = entry.value;
      final old = _markers[id];
      final arrowId = id.startsWith('bus:')
          ? 'bus-heading:${id.substring(4)}'
          : null;
      final arrow = next[arrowId];
      final oldArrow = _markers[arrowId];
      if (old == marker &&
          oldArrow == arrow &&
          (old?.onTap != null) == (marker.onTap != null)) {
        continue;
      }
      updates.add({
        'id': id,
        'lat': marker.position.latitude,
        'lon': marker.position.longitude,
        'alpha': marker.alpha,
        'z': marker.zIndexInt,
        'title': marker.infoWindow.title,
        'subtitle': marker.infoWindow.snippet,
        'interactive': marker.onTap != null,
        // Avoid re-sending PNGs when only a vehicle's position changes.
        if (marker.icon != old?.icon) 'image': imageIndex(marker.icon),
        if (arrow?.icon != oldArrow?.icon) 'pointer': imageIndex(arrow?.icon),
        if (arrow != null) 'heading': arrow.rotation,
      });
    }
    final removed = _markers.keys
        .where((id) => !next.containsKey(id) && !id.startsWith('bus-heading:'))
        .toList();
    // Always refresh tap closures, including after a same-position ETA change.
    _markers = next;
    final linesChanged = !setEquals(_lines, widget.polylines);
    _lines = widget.polylines;
    final brightness = Theme.of(context).brightness;
    if (updates.isEmpty &&
        removed.isEmpty &&
        !linesChanged &&
        _brightness == brightness) {
      return;
    }
    _brightness = brightness;
    _send('update', {
      'dark': brightness == Brightness.dark,
      'images': [
        for (final icon in images.keys)
          {'png': icon.byteData, 'scale': icon.imagePixelRatio},
      ],
      'markers': updates,
      'remove': removed,
      if (linesChanged)
        'lines': [
          for (final line
              in (_lines.toList()
                ..sort((a, b) => a.zIndex.compareTo(b.zIndex))))
            if (line.visible && line.points.length > 1)
              {
                'color': line.color.toARGB32(),
                'width': line.width,
                'points': Float64List.fromList([
                  for (final p in line.points) ...[p.latitude, p.longitude],
                ]),
              },
        ],
    });
  }

  @override
  Widget build(BuildContext context) => _available
      ? UiKitView(
          viewType: AppleBusMap.viewType,
          gestureRecognizers: buildGoogleMapGestureRecognizers(),
          onPlatformViewCreated: _created,
        )
      : const SizedBox.expand();
}
