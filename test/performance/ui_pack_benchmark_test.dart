// CPU-only parser benchmark, deliberately not an FPS assertion. Compare
// measurements on the same device and build mode with --reporter expanded.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';

void main() {
  test('decode representative and byte-limit pack snapshots', () {
    String sample(int pages, int siblings) => jsonEncode({
      'schema': 1,
      'id': 'test.snapshot',
      'name': 'Benchmark',
      'author': 'YABus',
      'version': 1,
      'pages': [
        for (var i = 0; i < pages; i++)
          {
            'id': 'p$i',
            'title': 'Page $i',
            'blocks': [
              {
                'type': 'actions',
                'items': ['search', 'favorites', 'nearby', 'map'],
              },
              {'type': 'departures', 'limit': 4},
              for (var j = 2; j < siblings; j++)
                {'type': 'text', 'style': 'title', 'text': '臺灣公車' * 26},
            ],
          },
      ],
    });

    String maxTrees() {
      final doc = jsonDecode(sample(1, 5)) as Map;
      final header = {
        'type': 'row',
        'children': [
          ...List.filled(3, {'type': 'use', 'id': 'icons'}),
          ...List.filled(5, {'type': 'field', 'bind': 'route'}),
        ],
      };
      final row = {
        'type': 'column',
        'children': [
          ...List.filled(3, {'type': 'use', 'id': 'icons'}),
          for (final bind in ['route', 'direction', 'stop'])
            {'type': 'field', 'bind': bind},
          {'type': 'eta'},
          {'type': 'button', 'action': 'open'},
        ],
      };
      doc['components'] = [
        {
          'id': 'icons',
          'body': {
            'type': 'wrap',
            'children': List.filled(8, {
              'type': 'icon',
              'name': 'bus',
              'ink': 'accent',
            }),
          },
        },
      ];
      doc['surfaces'] = {
        'route': {'header': header, 'item': row},
        'arrival': {'item': row},
      };
      final source = jsonEncode(doc);
      final pack = UiPack.decode(source);
      for (final tree in [
        pack.route!.header!,
        pack.route!.item,
        pack.arrival!,
      ]) {
        expect(tree.nodeCount, TransitTemplate.maxNodes);
      }
      return source;
    }

    for (final source in [sample(1, 5), sample(3, 16), maxTrees()]) {
      final size = utf8.encode(source).length;
      expect(size, lessThanOrEqualTo(UiPack.maxBytes));
      for (var i = 0; i < 12; i++) {
        expect(UiPack.decode(source).source, source);
      }
      final samples = <int>[];
      for (var i = 0; i < 80; i++) {
        final watch = Stopwatch()..start();
        final pack = UiPack.decode(source);
        samples.add(watch.elapsedMicroseconds);
        expect(pack.hasDepartures, isTrue);
      }
      samples.sort();
      // ignore: avoid_print
      print(
        'pack decode $size bytes: median=${samples[40]}us p95=${samples[75]}us',
      );
    }
  });
}
