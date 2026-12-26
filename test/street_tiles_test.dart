import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taiwanbus_flutter/core/street_tiles.dart';

List<int> _varint(int value) => [
  for (; value > 127; value >>= 7) value & 127 | 128,
  value,
];
List<int> _bytes(int field, List<int> data) => [
  ..._varint(field << 3 | 2),
  ..._varint(data.length),
  ...data,
];
List<int> _number(int field, int value) => [
  ..._varint(field << 3),
  ..._varint(value),
];
int _signed(int value) => value < 0 ? -value * 2 - 1 : value * 2;

/// A line or an area through the [points], as a vector tile has it.
List<int> _feature(
  int type,
  List<(int, int)> points, {
  List<int> tags = const [],
}) {
  final geometry = <int>[9];
  var (x, y) = (0, 0);
  for (final (index, point) in points.indexed) {
    if (index == 1) geometry.addAll(_varint((points.length - 1) << 3 | 2));
    geometry
      ..addAll(_varint(_signed(point.$1 - x)))
      ..addAll(_varint(_signed(point.$2 - y)));
    (x, y) = point;
  }
  if (type == 3) geometry.add(15);
  return [..._bytes(2, tags), ..._number(3, type), ..._bytes(4, geometry)];
}

List<int> _layer(
  String name,
  List<List<int>> features, {
  List<String> keys = const [],
  List<String> values = const [],
}) => _bytes(3, [
  ..._bytes(1, utf8.encode(name)),
  for (final feature in features) ..._bytes(2, feature),
  for (final key in keys) ..._bytes(3, utf8.encode(key)),
  for (final value in values) ..._bytes(4, _bytes(1, utf8.encode(value))),
  ..._number(5, 4096),
]);

Uint8List _tile() => Uint8List.fromList([
  ..._layer('water', [
    _feature(3, [(0, 0), (4096, 0), (4096, 2048)]),
  ]),
  ..._layer(
    'transportation',
    [
      _feature(2, [(1024, 0), (1024, -1024)], tags: [0, 0]),
      _feature(2, [(0, 0), (2048, 2048), (4096, 2048)], tags: [0, 1]),
      // Below the ground, and a footpath.
      _feature(2, [(0, 0), (9, 9)], tags: [0, 1, 1, 2]),
      _feature(2, [(0, 0), (9, 9)], tags: [0, 3]),
    ],
    keys: ['class', 'brunnel'],
    values: ['primary', 'minor', 'tunnel', 'path'],
  ),
  ..._layer('poi', [
    _feature(1, [(5, 5)]),
  ]),
]);

void main() {
  test('reads streets and water, and leaves out what is not drawn', () {
    final tile = decodeStreetTile(_tile());
    expect(tile.keys, {
      StreetShape.water,
      StreetShape.highway,
      StreetShape.street,
    });
    expect(tile[StreetShape.water]!.single, [0, 0, 1, 0, 1, .5]);
    expect(tile[StreetShape.highway]!.single, [.25, 0, .25, -.25]);
    expect(tile[StreetShape.street]!.single, [0, 0, .5, .5, 1, .5]);
  });

  test('asks for each tile once, and keeps it on the device', () async {
    final folder = await Directory.systemTemp.createTemp('streets');
    addTearDown(() => folder.delete(recursive: true));
    final asked = <String>[];
    var online = false;
    final client = MockClient((request) async {
      asked.add(request.url.path);
      if (!online) return http.Response('', 503);
      return request.url.path == '/planet'
          ? http.Response(
              jsonEncode({
                'tiles': ['https://tiles.openfreemap.org/week/{z}/{x}/{y}.pbf'],
              }),
              200,
            )
          : http.Response.bytes(_tile(), 200);
    });
    StreetTiles open() =>
        StreetTiles(client: client, directory: () async => folder);

    final tiles = open();
    await expectLater(tiles.load(14, 3, 4), throwsA(isA<HttpException>()));
    // The failure is not remembered.
    online = true;
    asked.clear();
    final (one, other) = await (
      tiles.load(14, 3, 4),
      tiles.load(14, 3, 4),
    ).wait;
    expect(one, same(other));
    expect(asked, ['/planet', '/week/14/3/4.pbf']);

    online = false;
    expect(await open().load(14, 3, 4), contains(StreetShape.water));
    expect(asked, hasLength(2));
  });
}
