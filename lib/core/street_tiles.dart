import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// What the street map draws, from the ground up.
enum StreetShape { park, water, building, stream, street, road, highway }

/// The shapes of one square of the map. Each shape is a list of x and y, where
/// 0 is the left or upper edge of the square and 1 the right or lower one.
typedef StreetTile = Map<StreetShape, List<Float32List>>;

/// Streets, water, parks and houses as shapes instead of pictures, so that a
/// map in the colours of the app can be drawn in any size without a blur.
///
/// The data is OpenStreetMap's in the OpenMapTiles schema, served by
/// OpenFreeMap: free of charge, without a key, and also for apps.
/// https://openfreemap.org
class StreetTiles {
  StreetTiles({http.Client? client, Future<Directory> Function()? directory})
    : _client = client ?? http.Client(),
      _directory = directory ?? getApplicationCacheDirectory;

  static StreetTiles instance = StreetTiles();

  /// The most detailed level there is. Closer views draw it larger.
  static const maxZoom = 14;
  static const _source = 'https://tiles.openfreemap.org/planet';
  static const _userAgent =
      'tw.avianjay.taiwanbus.flutter '
      '(+https://github.com/YetAnotherBusDeveloper/yetanotherbusapp)';
  static const _keepFor = Duration(days: 30);
  static const _timeout = Duration(seconds: 15);
  static const _tilesInMemory = 24;

  final http.Client _client;
  final Future<Directory> Function() _directory;
  final _tiles = <(int, int, int), Future<StreetTile>>{};
  Future<String>? _template;

  /// Answers at once when the tile was asked for before.
  Future<StreetTile> load(int zoom, int x, int y) {
    final key = (zoom, x, y);
    // Put back at the end, so that the oldest goes first.
    final tile = _tiles.remove(key) ?? _load(zoom, x, y);
    _tiles[key] = tile;
    if (_tiles.length > _tilesInMemory) _tiles.remove(_tiles.keys.first);
    // A failure is not worth keeping: the network may be back next time.
    unawaited(
      tile.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_tiles[key], tile)) _tiles.remove(key);
        },
      ),
    );
    return tile;
  }

  Future<StreetTile> _load(int zoom, int x, int y) async {
    final file = await _file('$zoom-$x-$y.pbf');
    var data = await _read(file);
    if (data == null) {
      final template = await (_template ??= _loadTemplate());
      final response = await _client
          .get(
            Uri.parse(
              template
                  .replaceFirst('{z}', '$zoom')
                  .replaceFirst('{x}', '$x')
                  .replaceFirst('{y}', '$y'),
            ),
            headers: const {if (!kIsWeb) 'User-Agent': _userAgent},
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException('Street tile: ${response.statusCode}');
      }
      data = response.bodyBytes;
      try {
        await file?.writeAsBytes(data);
      } catch (_) {
        // The map works without a copy on the device.
      }
    }
    return compute(decodeStreetTile, data);
  }

  /// The address of the tiles changes with every week's data.
  Future<String> _loadTemplate() async {
    try {
      final response = await _client
          .get(
            Uri.parse(_source),
            headers: const {if (!kIsWeb) 'User-Agent': _userAgent},
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException('Street map: ${response.statusCode}');
      }
      final source = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      return (source['tiles'] as List).first as String;
    } catch (_) {
      _template = null;
      rethrow;
    }
  }

  Future<File?> _file(String name) async {
    if (kIsWeb) return null;
    try {
      final folder = Directory('${(await _directory()).path}/streets');
      await folder.create(recursive: true);
      return File('${folder.path}/$name');
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _read(File? file) async {
    try {
      if (file == null || !await file.exists()) return null;
      final age = DateTime.now().difference(await file.lastModified());
      return age > _keepFor ? null : await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }
}

/// Reads the shapes out of a tile in the Mapbox Vector Tile format 2.1.
StreetTile decodeStreetTile(Uint8List data) {
  final tile = <StreetShape, List<Float32List>>{};
  for (final (field, layer) in _Reader(data).messages()) {
    if (field == 3) _readLayer(layer, tile);
  }
  return tile;
}

StreetShape? _shapeOf(String layer, String? kind) => switch (layer) {
  'water' => StreetShape.water,
  'waterway' => StreetShape.stream,
  'building' => StreetShape.building,
  'park' => StreetShape.park,
  'landcover' when kind == 'grass' || kind == 'wood' => StreetShape.park,
  'landuse' when kind == 'pitch' || kind == 'cemetery' => StreetShape.park,
  'transportation' => switch (kind) {
    'motorway' || 'trunk' || 'primary' => StreetShape.highway,
    'secondary' || 'tertiary' => StreetShape.road,
    'minor' || 'service' || 'busway' => StreetShape.street,
    _ => null,
  },
  _ => null,
};

void _readLayer(Uint8List layer, StreetTile tile) {
  var name = '';
  var extent = 4096;
  final keys = <String>[];
  final values = <String?>[];
  final features = <Uint8List>[];
  final reader = _Reader(layer);
  while (reader.next()) {
    switch (reader.field) {
      case 1:
        name = utf8.decode(reader.bytes);
      case 2:
        features.add(reader.bytes);
      case 3:
        keys.add(utf8.decode(reader.bytes));
      case 4:
        final value = _Reader(reader.bytes);
        values.add(
          value.next() && value.field == 1 ? utf8.decode(value.bytes) : null,
        );
      case 5:
        extent = reader.number;
    }
  }
  const known = {
    'water',
    'waterway',
    'building',
    'park',
    'landcover',
    'landuse',
    'transportation',
  };
  if (!known.contains(name)) return;
  final kindKey = keys.indexOf('class');
  final brunnelKey = keys.indexOf('brunnel');

  for (final feature in features) {
    String? kind;
    var isTunnel = false;
    var type = 0;
    Uint8List? geometry;
    final reader = _Reader(feature);
    while (reader.next()) {
      switch (reader.field) {
        case 2:
          final tags = _Reader(reader.bytes);
          while (!tags.isDone) {
            final key = tags.varint();
            final value = tags.varint();
            if (value >= values.length) continue;
            if (key == kindKey) kind = values[value];
            if (key == brunnelKey) isTunnel = values[value] == 'tunnel';
          }
        case 3:
          type = reader.number;
        case 4:
          geometry = reader.bytes;
      }
    }
    final shape = _shapeOf(name, kind);
    // Lines are 2 and areas 3. Points, such as the end of a lane, are nothing
    // to draw, and neither is what runs below the ground.
    final isArea = shape != null && shape.index <= StreetShape.building.index;
    if (shape == null || geometry == null || isTunnel) continue;
    if (type != (isArea ? 3 : 2)) continue;
    _readGeometry(geometry, extent, tile[shape] ??= []);
  }
}

void _readGeometry(Uint8List geometry, int extent, List<Float32List> shapes) {
  final reader = _Reader(geometry);
  var x = 0;
  var y = 0;
  var points = <double>[];
  void finish() {
    if (points.length >= 4) shapes.add(Float32List.fromList(points));
    points = [];
  }

  while (!reader.isDone) {
    final command = reader.varint();
    final count = command >> 3;
    switch (command & 7) {
      case 1 || 2:
        for (var i = 0; i < count; i++) {
          if (command & 7 == 1) finish();
          x += reader.signed();
          y += reader.signed();
          points
            ..add(x / extent)
            ..add(y / extent);
        }
      default:
        finish();
    }
  }
  finish();
}

/// The parts of Protocol Buffers that vector tiles need.
class _Reader {
  _Reader(this.data);

  final Uint8List data;
  int _at = 0;

  int field = 0;
  int number = 0;
  Uint8List bytes = Uint8List(0);

  bool get isDone => _at >= data.length;

  int varint() {
    var result = 0;
    // Multiplied, because shifts have only 32 bits on the web.
    var place = 1;
    while (true) {
      final byte = data[_at++];
      result += (byte & 127) * place;
      if (byte < 128) return result;
      place *= 128;
    }
  }

  int signed() {
    final value = varint();
    return value.isEven ? value ~/ 2 : -(value ~/ 2) - 1;
  }

  bool next() {
    if (isDone) return false;
    final key = varint();
    field = key >> 3;
    switch (key & 7) {
      case 0:
        number = varint();
      case 1:
        _at += 8;
      case 2:
        final length = varint();
        final end = math.min(_at + length, data.length);
        bytes = Uint8List.sublistView(data, _at, end);
        _at = end;
      case 5:
        _at += 4;
      default:
        throw const FormatException('Unknown kind of field in a street tile');
    }
    return true;
  }

  Iterable<(int, Uint8List)> messages() sync* {
    while (next()) {
      yield (field, bytes);
    }
  }
}
