import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';

import 'fixtures.dart';

void main() {
  const stop = {'type': 'field', 'bind': 'stop'};
  const eta = {'type': 'eta'};
  const open = {'type': 'button', 'action': 'open'};
  const rule = {'type': 'rule'};
  const expand = {'type': 'button', 'action': 'expand'};
  const extra = {'type': 'rule', 'when': 'expanded'};
  const route = {'type': 'field', 'bind': 'route'};
  const direction = {'type': 'field', 'bind': 'direction'};
  const use = {'type': 'use', 'id': 'a'};
  Map<String, Object> group(List children) => {
    'type': 'row',
    'children': children,
  };
  Map<String, Object?> data({
    List? row,
    Map? header,
    List? parts,
    Map? arrival,
    Map<String, Object?>? options,
  }) => {
    ...document(),
    'components': ?parts,
    'surfaces': {
      if (arrival != null) ...{'station': {}, 'arrival': arrival},
      'route': {
        'header': ?header,
        'item': group(row ?? [stop, eta]),
        ...?options,
      },
    },
  };
  UiPack decode(Object json) => UiPack.decode(jsonEncode(json));
  void reject(Map input, [PackIssue? expected]) {
    expect(
      () => decode(input),
      throwsA(
        isA<PackFormatException>().having(
          (error) => error.issue,
          'issue',
          expected ?? anything,
        ),
      ),
    );
  }

  test('old, imported and cloned documents keep their release identity', () {
    for (final asset in [
      'focus',
      'night-lines',
      'paper',
      'platform',
      'ramble',
      'shifts',
    ]) {
      final pack = example(asset);
      expect(pack.route, isNull);
      expect(pack.arrival, isNull);
      expect(pack.transitActions, isEmpty);
      expect(decode(pack.draft()).source, pack.source);
    }
    for (final asset in ['radar', 'ticket']) {
      final pack = example(asset);
      final parsed = PackImport.parse(pack.source);
      expect(parsed.convertedTheme, isFalse);
      expect(parsed.pack.digest, pack.digest);
      expect(pack.route!.item.scope, TransitScope.stop);
      expect(pack.arrival!.scope, TransitScope.arrival);
      expect(pack.transitActions, contains(TransitAction.open));
      expect(() => pack.route!.dock.clear(), throwsUnsupportedError);
      expect(() => pack.route!.item.tests.clear(), throwsUnsupportedError);
      expect(
        () => (pack.route!.item.root as PieceGroup).children.clear(),
        throwsUnsupportedError,
      );
    }
    expect(example('ticket').transitActions, contains(TransitAction.remind));
    expect(example('radar').route!.header!.hasFleet, isTrue);
    expect(example('radar').route!.item.hasVehiclesSlot, isTrue);
    expect(example('ticket').route!.item.expandable, isTrue);
  });

  test(
    'a forward referenced component is expanded separately per host scope',
    () {
      final pack = decode(
        data(
          row: [eta, use],
          arrival: {
            'item': group([eta, use, route, direction]),
          },
          parts: [
            {
              'id': 'a',
              'body': {'type': 'use', 'id': 'b'},
            },
            {'id': 'b', 'body': stop},
          ],
        ),
      );
      expect(pack.route!.item.nodeCount, 5);
      expect(pack.arrival!.nodeCount, 7);
      final pieces = (pack.route!.item.root as PieceGroup).children;
      expect(pieces.first, isA<PieceEta>());
      expect(
        ((pieces.last as PieceUse).body as PieceUse).body,
        isA<PieceField>(),
      );
    },
  );

  test('valid in one scope cannot promote an action or binding to another', () {
    for (final body in [
      {'type': 'button', 'action': 'remind'},
      {'type': 'button', 'action': 'map'},
      {'type': 'field', 'bind': 'number'},
      {'type': 'vehicles'},
      {'type': 'rule', 'when': '!hasDestination'},
    ]) {
      final parts = [
        {'id': 'a', 'body': body},
      ];
      decode(data(row: [stop, eta, use], parts: parts));
      reject(
        data(
          row: [stop, eta, use],
          parts: parts,
          arrival: {
            'item': group([route, direction, stop, eta, use]),
          },
        ),
      );
    }
    for (final header in [
      stop,
      eta,
      open,
      {'type': 'vehicles'},
      {'type': 'field', 'bind': 'number'},
      {'type': 'rule', 'when': 'first'},
    ]) {
      reject(data(header: header));
    }
    reject(
      data(
        row: [
          stop,
          eta,
          {'type': 'fleet'},
        ],
      ),
    );
    reject({
      ...document(),
      'surfaces': {
        'arrival': {
          'item': group([stop, eta, route, direction]),
        },
      },
    }, PackIssue.unreachable);
    reject(
      data(
        arrival: {
          'item': group([stop, eta, route]),
        },
      ),
    );
  });

  test(
    'identity, time and access cannot depend on conditions, including ancestors',
    () {
      for (final row in [
        [eta],
        [stop],
        [stop, eta, eta],
        [stop, stop, eta],
        [
          eta,
          {...stop, 'when': 'dark'},
        ],
        [
          stop,
          {
            ...group([eta]),
            'when': 'wide',
          },
        ],
        [
          stop,
          eta,
          {'type': 'vehicles', 'when': 'first'},
        ],
        [
          stop,
          eta,
          {'type': 'vehicles'},
          {'type': 'vehicles'},
        ],
        [stop, eta, extra],
        [stop, eta, expand],
        [
          stop,
          eta,
          extra,
          {...expand, 'when': 'expanded'},
        ],
      ]) {
        reject(data(row: row));
      }
      reject(
        data(
          row: [
            stop,
            {...use, 'when': '!loading'},
          ],
          parts: [
            {'id': 'a', 'body': eta},
          ],
        ),
      );
      for (final row in [
        [stop, eta, open],
        [stop, eta, extra],
        [
          stop,
          eta,
          extra,
          {...open, 'when': 'expanded'},
        ],
      ]) {
        reject(
          data(row: row, options: {'tap': 'expand'}),
          PackIssue.unreachable,
        );
      }
      decode(data(row: [stop, eta, open, extra], options: {'tap': 'expand'}));
      decode(data(row: [stop, eta, expand, extra]));
    },
  );

  test(
    'hidden branches cannot smuggle input, strings, callbacks or unsafe properties',
    () {
      for (final bad in [
        {'type': 'field', 'bind': 'account.email'},
        {'type': 'field', 'bind': 'nearest.lat'},
        {'type': 'field', 'bind': 'eta'},
        {'type': 'field', 'bind': 'route', 'style': '-1'},
        {'type': 'button', 'action': 'startTrip'},
        {'type': 'button', 'action': 'open', 'stopId': 7},
        {'type': 'button', 'action': 'favorite', 'label': 'Details'},
        {'type': 'button', 'action': 'trip', 'uri': 'file:'},
        {'type': 'rule', 'onLoad': 'map'},
        {'type': 'text', 'text': '3 min'},
        {'type': 'icon', 'name': 'arbitrary'},
        {'type': 'icon', 'name': 'clock', 'size': 41},
        {'type': 'icon', 'name': 'clock', 'ink': null},
        {'type': 'webview'},
        {'type': 42},
        {'type': null},
        {},
        {...rule, 'weight': 0},
        {...rule, 'weight': 7},
        {
          ...group([rule]),
          'gap': 21,
        },
        {
          ...group([rule]),
          'fold': 901,
        },
        {
          ...group([rule]),
          'inset': -1,
        },
        {
          ...group([rule]),
          'radius': 33,
        },
        {
          ...group([rule]),
          'type': 'wrap',
          'fold': 0,
        },
        group([]),
        group(List.filled(9, rule)),
      ]) {
        reject(
          data(
            row: [
              stop,
              eta,
              {...bad, 'when': '!wide'},
            ],
          ),
        );
      }
      for (final size in [47, 77, true, '60', null]) {
        reject(
          data(
            row: [
              stop,
              {...eta, 'size': size},
            ],
          ),
        );
      }
      for (final value in [
        '!!first',
        'hasLocation',
        'account.name',
        null,
        0,
        [],
      ]) {
        reject(data(header: {...rule, 'when': value}));
      }
      for (final dock in [
        [],
        ['map', 'map'],
        ['open'],
        ['info', 'map', 'trip', 'saveRoute'],
        ['favorite'],
        ['remind'],
      ]) {
        reject(data(options: {'dock': dock}));
      }
      for (final key in [
        'tap',
        'map',
        'gap',
        'directions',
        'item',
        'header',
        'dock',
      ]) {
        reject(data(options: {key: null}));
      }
    },
  );

  test(
    'fragment ids, reachability, recursion and per-expansion budgets are enforced',
    () {
      reject(data(row: [eta, stop, use]), PackIssue.reference);
      reject(
        data(
          row: [eta, stop, use],
          parts: [
            {'id': 'a', 'body': use},
          ],
        ),
        PackIssue.reference,
      );
      reject(
        data(
          row: [eta, stop, use],
          parts: [
            {
              'id': 'a',
              'body': {'type': 'use', 'id': 'b'},
            },
            {'id': 'b', 'body': use},
          ],
        ),
        PackIssue.reference,
      );
      reject(
        data(
          parts: [
            {'id': 'a', 'body': rule},
          ],
        ),
        PackIssue.unreachable,
      );
      reject(
        data(parts: List.filled(2, {'id': 'a', 'body': rule})),
        PackIssue.duplicate,
      );
      reject(
        data(parts: List.generate(13, (i) => {'id': 'x$i', 'body': rule})),
        PackIssue.limit,
      );
      reject(
        data(
          header: group(List.filled(4, use)),
          parts: [
            {'id': 'a', 'body': group(List.filled(8, rule))},
          ],
        ),
        PackIssue.limit,
      );
      final tree = decode(
        data(
          header: group([...List.filled(3, use), ...List.filled(5, rule)]),
          parts: [
            {'id': 'a', 'body': group(List.filled(8, rule))},
          ],
        ),
      );
      expect(tree.route!.header!.nodeCount, TransitTemplate.maxNodes);
      reject(
        data(
          header: group([
            group(List.filled(8, {'type': 'button', 'action': 'map'})),
            {'type': 'button', 'action': 'trip'},
          ]),
        ),
        PackIssue.limit,
      );
      reject(
        data(
          header: {'type': 'use', 'id': 'a0'},
          parts: [
            for (var i = 0; i < 8; i++)
              {
                'id': 'a$i',
                'body': i == 7 ? rule : {'type': 'use', 'id': 'a${i + 1}'},
              },
          ],
        ),
        PackIssue.limit,
      );
    },
  );

  test(
    'mutually exclusive alternatives can reorder live fields but cannot drop them',
    () {
      Map branch(Object yes, Object no) => {
        'type': 'choose',
        'test': 'destination',
        'children': [yes, no],
      };
      final legal = decode(
        data(
          row: [
            branch(
              group([
                stop,
                {...eta, 'size': 76},
                open,
              ]),
              group([
                eta,
                stop,
                open,
                {'type': 'button', 'action': 'favorite'},
              ]),
            ),
            extra,
          ],
          options: {'tap': 'expand'},
        ),
      );
      expect(legal.transitActions, contains(TransitAction.favorite));
      expect(legal.route!.item.tests, contains(TransitTest.destination));
      expect(
        (legal.route!.item.root as PieceGroup).children.first,
        isA<PieceChoice>(),
      );
      for (final malformed in [
        branch(eta, rule),
        branch(stop, rule),
        branch(eta, stop),
        branch({'type': 'vehicles'}, rule),
        branch(eta, branch(eta, rule)),
        branch(rule, {'type': 'button', 'action': 'external'}),
        {...branch(rule, rule), 'test': 'lat'},
        {
          ...branch(rule, rule),
          'children': [rule],
        },
        {...branch(rule, rule), 'when': '!dark', 'test': null},
      ]) {
        reject(data(row: [malformed, stop, eta]));
      }
      reject(
        data(
          row: [
            branch(group([stop, eta]), group([stop, eta])),
            eta,
          ],
        ),
        PackIssue.duplicate,
      );
      reject(
        data(
          row: [
            branch(group([stop, eta, open]), group([stop, eta])),
            extra,
          ],
          options: {'tap': 'expand'},
        ),
        PackIssue.unreachable,
      );
      reject(
        data(
          row: [
            branch(group([stop, eta, expand]), group([eta, stop])),
            extra,
          ],
        ),
        PackIssue.unreachable,
      );
      reject(
        data(
          row: [
            {...branch(eta, eta), 'when': 'dark'},
            stop,
          ],
        ),
        PackIssue.unreachable,
      );
      reject(
        data(
          row: [branch(use, use), stop],
          parts: [
            {
              'id': 'a',
              'body': group([eta, eta]),
            },
          ],
        ),
        PackIssue.duplicate,
      );
      reject(
        data(
          row: [
            stop,
            eta,
            branch(group(List.filled(5, open)), group(List.filled(5, open))),
          ],
        ),
        PackIssue.limit,
      );
    },
  );

  test('display switches are typed, local to a route, bounded and used', () {
    const layer = {
      'key': 'tools',
      'label': {'zh': '更多', 'en': 'More'},
      'initial': true,
    };
    const visible = {'type': 'rule', 'when': 'layer.tools'};
    const inverse = {'type': 'rule', 'when': '!layer.tools'};
    Map model(Object? layers) => data(
      options: {'layers': layers},
      header: inverse,
      row: [stop, eta, visible],
    );
    final pack = decode(model([layer]));
    expect(pack.route!.layers.single.label.zh, '更多');
    expect(pack.route!.item.layerMask, 1);
    expect(pack.route!.header!.layerMask, 1);
    expect(pack.initialFlags, isEmpty);
    expect(pack.route!.header!.root.when!.matches({}, 0), isTrue);
    expect(pack.route!.header!.root.when!.matches({}, 1), isFalse);
    for (final layers in [
      null,
      [],
      [null],
      [layer, layer],
      List.filled(4, layer),
      [
        {...layer, 'key': 'tools.'},
      ],
      [
        {...layer, 'label': ''},
      ],
      [
        {...layer, 'label': 'X' * 25},
      ],
      [
        {...layer, 'initial': 'true'},
      ],
      [
        {...layer, 'initial': null},
      ],
      [
        {...layer, 'onChange': 'map'},
      ],
      [
        layer,
        {...layer, 'key': 'other'},
      ],
      [
        layer,
        {'key': 'unused', 'label': 'Unused'},
      ],
    ]) {
      reject(model(layers));
    }
    reject(data(row: [stop, eta, visible]), PackIssue.reference);
    reject(
      data(
        row: [stop, eta, use],
        parts: [
          {'id': 'a', 'body': visible},
        ],
        options: {
          'layers': [layer],
        },
        arrival: {
          'item': group([route, direction, stop, eta, use]),
        },
      ),
      PackIssue.reference,
    );
    reject(
      data(
        row: [
          stop,
          eta,
          {...visible, 'when': 'flag.tools'},
        ],
        options: {
          'layers': [layer],
        },
      ),
    );
    final examplePack = example('layers');
    expect(examplePack.route!.layers, hasLength(2));
    expect(examplePack.route!.item.layerMask, 3);
    expect(examplePack.route!.header!.layerMask, 3);
    expect(examplePack.usesFavorites, isFalse);
  });

  test(
    'typography is bounded, optional and never interpreted as raw display text',
    () {
      for (final prop in [
        {'size': 11},
        {'size': 35},
        {'size': '22'},
        {'size': null},
        {'bold': 'yes'},
        {'bold': null},
        {'align': 'absolute'},
        {'align': null},
        {'text': 'Arrival in 5'},
        {'color': 'transparent'},
      ]) {
        reject(
          data(
            row: [
              {...stop, ...prop},
              eta,
            ],
          ),
        );
      }
      final pack = decode(
        data(
          row: [
            {...stop, 'size': 34, 'align': 'end', 'bold': true},
            eta,
          ],
        ),
      );
      final field =
          (pack.route!.item.root as PieceGroup).children.first as PieceField;
      expect(field.size, 34);
      expect(field.align, PieceAlign.end);
      expect(field.bold, isTrue);
    },
  );

  test('schema vocabulary and example documents track the compiler', () {
    final schema = jsonDecode(
      File('docs/ui-packs/pack-v1.schema.json').readAsStringSync(),
    );
    final defs = schema[r'$defs'];
    final piece = defs['piece'];
    final variants = piece['oneOf'] as List;
    final actions = variants[3]['properties']['action']['enum'];
    expect(actions, TransitAction.values.map((e) => e.name));
    expect(
      variants[1]['properties']['bind']['enum'],
      TransitField.values.map((e) => e.name),
    );
    expect(
      defs['route']['properties']['dock']['items']['enum'],
      TransitAction.routeTools.map((e) => e.name),
    );
    expect(
      schema['properties']['components']['maxItems'],
      TransitTemplate.maxComponents,
    );
    expect(
      variants[0]['properties']['children']['maxItems'],
      TransitTemplate.maxChildren,
    );
    final condition = RegExp(defs['pieceTest']['pattern']);
    for (final test in TransitTest.values) {
      expect(condition.hasMatch('!${test.name}'), isTrue);
    }
    final doc = File('docs/ui-packs/composition.md').readAsStringSync();
    final json = doc.split('```json').last.split('```').first;
    final pack = UiPack.decode(json);
    expect(pack.route!.header!.hasFleet, isTrue);
    expect(pack.arrival, isNotNull);
  });
}
