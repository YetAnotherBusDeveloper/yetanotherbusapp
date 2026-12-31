import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_catalog.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_draft.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_flow_editor.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Flutter bundles the approved catalogue for offline use', () async {
    final catalog = await PackCatalog.load(rootBundle);
    expect(catalog.incomplete, isFalse);
    expect(
      catalog.packs.map((pack) => pack.id),
      containsAll(['yabus.focus', 'yabus.ramble', 'yabus.platform']),
    );
  });

  test(
    'editor schema and runtime agree on version, limits and capabilities',
    () {
      final schema =
          jsonDecode(
                File('docs/ui-packs/pack-v1.schema.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final defs = schema[r'$defs'];
      final props = schema['properties'];
      final leaves = defs['leaf']['oneOf'] as List;
      final actions = leaves[1]['properties'];
      expect(props['schema']['const'], UiPack.schema);
      expect(props['version']['maximum'], UiPack.maxVersion);
      expect(props['modes']['items']['enum'], UiPack.defaultModes);
      expect(props['pages']['maxItems'], UiPack.maxPages);
      expect(
        defs['page']['properties']['blocks']['maxItems'],
        UiPack.maxSiblings,
      );
      expect(
        defs['page']['properties']['icon']['enum'],
        PackPageIcon.values.map((e) => e.name),
      );
      expect(
        leaves[0]['properties']['bind']['enum'],
        PackBinding.values.map((e) => e.wireName),
      );
      expect(
        actions['items']['items']['oneOf'][0]['enum'],
        PackAction.values.where((e) => e != PackAction.page).map((e) => e.name),
      );
      expect(
        defs['search']['properties']['fields']['items']['enum'],
        PackResultField.values.map((e) => e.name),
      );
      final station = defs['station']['properties'];
      final transit = defs['transit']['properties'];
      expect(
        transit['mobile']['enum'],
        PackMobileNavigation.values.map((e) => e.name),
      );
      expect(transit['rail']['enum'], PackRailSide.values.map((e) => e.name));
      expect(
        station['sides']['enum'],
        PackStationSides.values.map((e) => e.name),
      );
      expect(
        station['layout']['enum'],
        DepartureLayout.values.map((e) => e.name),
      );
      expect(
        station['times']['enum'],
        DepartureTimeStyle.values.map((e) => e.name),
      );
      expect(
        defs['departures']['properties']['times']['enum'],
        DepartureTimeStyle.values.map((e) => e.name),
      );
      expect(
        (defs['palette']['properties'] as Map).keys,
        unorderedEquals(['header', ...PackColor.values.map((e) => e.name)]),
      );
    },
  );

  Matcher issue([PackIssue? issue]) => throwsA(
    isA<PackFormatException>().having(
      (e) => e.issue,
      'issue',
      issue ?? anything,
    ),
  );

  test('flow edits repair entry links and stay detached from the original', () {
    final draft = fixture().draft();
    final edit = PackFlow(draft)..stack = true;
    final target = edit.add('Trains', PackPageIcon.rail);
    final first = edit.finish();
    final second = edit.finish();
    expect(second, first);
    final pack = UiPack.decode(jsonEncode(first));
    final link = pack.pages.first.blocks.last as PackActions;
    expect(link.items.single.page, target);
    expect(pack.pages.last.icon, PackPageIcon.rail);
    expect(draft['pages'], hasLength(1));
    final after = PackFlow(first)..remove(1);
    final pruned = UiPack.decode(jsonEncode(after.finish()));
    expect(pruned.pages, hasLength(1));
    expect(pruned.pages.single.blocks, hasLength(1));
    expect(pruned.source, isNot(contains('page:$target')));
    expect(first['pages'], hasLength(2));
  });

  test('visual graph edits never bypass document limits', () {
    final draft = fixture().draft();
    final flow = PackFlow(draft);
    for (var i = 1; i < UiPack.maxPages; i++) {
      flow.add('Page $i', PackPageIcon.page);
    }
    expect(
      () => flow.add('Overflow', PackPageIcon.walk),
      issue(PackIssue.limit),
    );
    flow.modes.removeLast();
    expect(flow.finish, issue(PackIssue.invalidValue));
    expect(draft['pages'], hasLength(1));
  });

  test(
    'bounded undo groups typing, restores pages, and branches on a new edit',
    () {
      final draft = example('platform').draft();
      final original = jsonEncode(draft);
      final history = PackDraftHistory();
      for (final name in ['1', '12', '123']) {
        history.beforeEdit(draft, 1, field: 'name');
        draft['name'] = name;
      }
      expect(history.restore(draft, 0, redo: false), 1);
      expect(jsonEncode(draft), original);
      expect(history.canUndo, isFalse);
      expect(history.restore(draft, 1, redo: true), 0);
      expect(draft['name'], '123');
      history.restore(draft, 0, redo: false);
      for (var i = 0; i < PackDraftHistory.capacity + 4; i++) {
        history.beforeEdit(draft, 0);
        draft['name'] = '$i';
      }
      expect(history.canRedo, isFalse);
      for (var i = 0; i < PackDraftHistory.capacity; i++) {
        history.restore(draft, 0, redo: false);
      }
      expect(history.canUndo, isFalse);
      expect(draft['name'], '3');
    },
  );

  test(
    'deleting a page repairs even inverted conditions on its nested flags',
    () {
      final draft = fixture().draft();
      final flow = PackFlow(draft)..add('Options', PackPageIcon.page);
      flow.pages.last['blocks'] = [
        {
          'type': 'panel',
          'blocks': [
            {'type': 'toggle', 'key': 'optional', 'label': 'Show extra'},
          ],
        },
      ];
      final blocks = flow.pages.first['blocks'] as List;
      blocks.first['when'] = '!flag.optional';
      expect(UiPack.decode(jsonEncode(flow.finish())).initialFlags, {
        'optional': false,
      });
      flow.remove(1);
      final pack = UiPack.decode(jsonEncode(flow.finish()));
      expect(pack.initialFlags, isEmpty);
      expect(pack.pages.single.blocks.single.when, isNull);
    },
  );
  void reject(Object? value, [PackIssue? why]) =>
      expect(() => UiPack.decode(jsonEncode(value)), issue(why));

  test(
    'time gates are unambiguous across midnight and bounded per document',
    () {
      final shifts = example('shifts');
      expect(shifts.timeChanges, [330, 600, 1020]);
      expect(shifts.timeChanges.clear, throwsUnsupportedError);
      final ranges = [
        for (final block in shifts.pages.first.blocks.whereType<PackLabel>())
          ?block.when?.window,
      ];
      for (var m = 0; m < 1440; m++) {
        expect(ranges.where((range) => range.contains(m)), hasLength(1));
      }
      expect(ranges.last.contains(0), isTrue);
      expect(ranges.last.contains(330), isFalse);
      expect(ranges.last.contains(1020), isTrue);
      expect(ranges.last.wireName, 'time:17:00-05:30');
      for (final when in [
        'time',
        'time:9:00-12:00',
        'time:06:00-06:00',
        'time:24:00-01:00',
        'time:00:60-12:00',
        '!!time:01:00-12:00',
        'time:08:00-11:00Z',
      ]) {
        reject(
          document(
            blocks: [
              {'type': 'divider', 'when': when},
            ],
          ),
        );
      }
      reject(
        document(
          blocks: [
            for (var i = 0; i < 7; i++)
              {'type': 'divider', 'when': 'time:00:0$i-01:0$i'},
          ],
        ),
        PackIssue.limit,
      );
    },
  );

  test(
    'all catalogue files and author examples use the production contract',
    () {
      final ids = <String>{};
      for (final file in Directory(
        'assets/ui_packs',
      ).listSync().whereType<File>()) {
        final pack = UiPack.decode(file.readAsStringSync());
        expect(ids.add(pack.id), isTrue);
        expect(UiPack.decode(pack.source).source, pack.source);
      }
      expect(ids.length, greaterThanOrEqualTo(2));
      for (final file in ['spec.md', 'author-brief.md']) {
        final spec = File('docs/ui-packs/$file').readAsStringSync();
        final samples = RegExp(r'```json\s*([\s\S]+?)```').allMatches(spec);
        expect(samples, isNotEmpty, reason: file);
        for (final sample in samples) {
          UiPack.decode(sample.group(1)!);
        }
      }
    },
  );

  test(
    'decoding compiles capabilities and immutable values, not runtime data',
    () {
      final board = example('platform');
      expect(board.station!.sides, PackStationSides.overview);
      expect(board.station!.times, DepartureTimeStyle.ring);
      expect(board.usesFavorites && board.hasDepartures, isTrue);
      expect(board.name.inLanguage('zh'), '月台時計');
      expect(board.theme.seed, 0xff1f4fa3);
      final guide = example('ramble');
      expect(guide.usesFavorites, isFalse);
      expect(guide.navigation, PackNavigation.stack);
      expect(guide.modes[1], 'youbike');
      final flags = example('focus').initialFlags;
      expect(flags, {'more': false});
      expect(() => flags['more'] = true, throwsUnsupportedError);
      expect(() => board.pages.first.blocks.clear(), throwsUnsupportedError);
      expect(() => guide.modes.clear(), throwsUnsupportedError);
      final draft = guide.draft()..['name'] = 'Edited';
      expect(guide.name.en, 'Ramble');
      expect(UiPack.decode(jsonEncode(draft)).name.zh, 'Edited');
    },
  );

  test('reject unsupported, misspelled, malicious and null fields', () {
    for (final override in [
      {'theme': null},
      {
        'theme': {'seed': '#ffeeaa00'},
      },
      {
        'theme': {'spacing': 'infinite'},
      },
      {'navigation': 'webview'},
      for (final invalid in [
        {'mobile': 'hidden'},
        {'rail': 'overlay'},
        {
          'modes': ['bus'],
        },
        {'icon': 'custom'},
      ])
        {
          'surfaces': {'transit': invalid},
        },
      {
        'surfaces': {'account': {}},
      },
      {
        'surfaces': {'search': null},
      },
      for (final invalid in [
        null,
        {'sides': 'hide'},
        {'limit': 1},
        {'times': 'fake'},
        {'onTap': 'search'},
        {'refresh': true},
      ])
        {
          'surfaces': {'station': invalid},
        },
      {
        'surfaces': {
          'search': {'input': 'overlay'},
        },
      },
      {
        'surfaces': {
          'search': {
            'fields': ['route', 'stop'],
          },
        },
      },
      {
        'surfaces': {
          'search': {
            'fields': ['route', 'stop', 'stop'],
          },
        },
      },
      {
        'surfaces': {
          'search': {
            'fields': ['route', 'stop', 'history'],
          },
        },
      },
      {
        'surfaces': {
          'search': {'onTap': 'nearby'},
        },
      },
      {'author': 'x\u202ey'},
      {'name': 'x\nb'},
      {
        'description': {'en': 'Missing a language'},
      },
      {
        'name': {'en': '', 'zh': '測試'},
      },
      {'id': '../unsafe'},
      {'id': 'UPPER'},
      {'id': 'x' * 49},
      {'version': true},
      {'version': 0},
      {'version': 1000000},
      {'version': 1.3},
      {'pages': []},
      {
        'modes': ['bus'],
      },
      {
        'modes': ['bus', 'metro', 'tra', 'thsr', 'bus'],
      },
      {
        'modes': ['bus', 'metro', 'tra', 'thsr', 'custom'],
      },
    ]) {
      reject({...document(), ...override});
    }
    reject({...document(), 'schema': 2}, PackIssue.unsupportedSchema);
    reject({...document(), 'onLoad': 'anything'}, PackIssue.unknownField);
    final raw = fixture().source;
    for (final value in ['1e0', '1.0']) {
      expect(
        () =>
            UiPack.decode(raw.replaceFirst('"version":1', '"version":$value')),
        issue(),
      );
    }
  });

  test(
    'does not silently merge duplicate or escaped keys; strings stay inert',
    () {
      expect(
        () => UiPack.decode(r'{"id":1,"\u0069d":2}'),
        issue(PackIssue.duplicate),
      );
      expect(
        () => UiPack.decode(r'{"a":[{"b":3,"b":4}]}'),
        issue(PackIssue.duplicate),
      );
      final tricky = r'"a": 1.2 \\ { [ ] } " { }';
      final pack = UiPack.decode(jsonEncode({...document(), 'name': tricky}));
      expect(pack.name.zh, tricky);
      expect(() => UiPack.decode(r'{"name":"\ud800","schema":1}'), issue());
      try {
        UiPack.decode('{"schema":1,"private input": 1}');
        fail('Expected rejection');
      } on PackFormatException catch (e) {
        expect(e.toString(), isNot(contains('private input')));
      }
    },
  );

  test('all branches are checked, including ones invisible at startup', () {
    for (final block in [
      {'type': 'script'},
      {'type': 'text', 'bind': 'account.email'},
      {'type': 'text', 'bind': 'clock', 'text': 'both'},
      {'type': 'text', 'text': ' '},
      {'type': 'text', 'text': 'x' * 141},
      {'type': 'text', 'text': 'A', 'style': 'invisible'},
      {'type': 'text', 'text': 'A', 'url': 'https://invalid.example'},
      {
        'type': 'actions',
        'items': ['page'],
      },
      {
        'type': 'actions',
        'items': ['page:missing'],
      },
      {
        'type': 'actions',
        'items': ['account'],
      },
      {
        'type': 'actions',
        'items': ['/search'],
      },
      {
        'type': 'actions',
        'items': ['https://invalid.example'],
      },
      {
        'type': 'actions',
        'items': ['map', 'map'],
      },
      {'type': 'actions', 'items': []},
      {
        'type': 'actions',
        'items': [
          {'open': 'nearby'},
        ],
      },
      {'type': 'toggle', 'label': 'A', 'key': 'x', 'initial': 1},
      {'type': 'toggle', 'label': 'A', 'key': 'x.y'},
      {'type': 'departures', 'limit': 9},
      {'type': 'departures', 'interval': 0},
      {'type': 'divider', 'when': '!flag.missing'},
      {'type': 'divider', 'when': '!!dark'},
      {'type': 'divider', 'when': 'location.allowed'},
      {
        'type': 'panel',
        'blocks': [
          {'type': 'departures'},
        ],
      },
      {
        'type': 'panel',
        'blocks': [
          {
            'type': 'panel',
            'blocks': [
              {'type': 'divider'},
            ],
          },
        ],
      },
    ]) {
      reject(
        document(
          blocks: [
            {'when': 'dark', ...block},
          ],
        ),
      );
    }
    final toggle = {'type': 'toggle', 'label': 'A', 'key': 'x'};
    reject(document(blocks: [toggle, toggle]), PackIssue.duplicate);
    final live = {'type': 'departures'};
    reject(document(blocks: [live, live]), PackIssue.limit);
    final guide = example('ramble').draft();
    (guide['pages'][0] as Map).remove('splitAfter');
    (guide['pages'][0] as Map)['blocks'] = [
      {'type': 'divider'},
    ];
    reject(guide, PackIssue.unreachable);
    (guide['pages'][1] as Map)['id'] = 'go';
    reject(guide, PackIssue.duplicate);
  });

  test('a wide split is an interior boundary, not arbitrary constraints', () {
    final draft = example('platform').draft();
    final first = (draft['pages'] as List).first as Map<String, dynamic>;
    final count = (first['blocks'] as List).length;
    for (final boundary in [0, -1, count, count + 1, true, null, '1']) {
      first['splitAfter'] = boundary;
      reject(draft);
    }
    first['splitAfter'] = count - 1;
    expect(UiPack.decode(jsonEncode(draft)).pages.first.splitAfter, count - 1);
    (first['blocks'] as List).removeLast();
    repairSplit(first);
    expect(UiPack.decode(jsonEncode(draft)).pages.first.splitAfter, count - 2);
    first['blocks'] = [
      {'type': 'divider'},
    ];
    repairSplit(first);
    expect(first.containsKey('splitAfter'), isFalse);
  });

  test(
    'raw UTF-8, nesting, page and expanded node budgets are independent',
    () {
      expect(
        () => UiPack.decode('[' * 2000 + ']' * 2000),
        issue(PackIssue.limit),
      );
      expect(() => UiPack.decode('站' * 5600), issue(PackIssue.limit));
      const divider = {'type': 'divider'};
      reject(
        document(
          blocks: List.filled(7, {
            'type': 'actions',
            'items': [
              'nearby',
              'search',
              'favorites',
              'map',
              'metro',
              'thsr',
              'tra',
              'youbike',
            ],
          }),
        ),
        PackIssue.limit,
      );
      reject(document(blocks: List.filled(17, divider)), PackIssue.limit);
      reject(
        document(
          blocks: List.filled(3, {
            'type': 'panel',
            'blocks': List.filled(16, divider),
          }),
        ),
        PackIssue.limit,
      );
      reject({...document(), 'pages': List.filled(6, null)}, PackIssue.limit);
    },
  );

  test('bounded malformed documents yield only sanitized validation errors', () {
    final random = Random(287);
    final input = fixture().source;
    const noise = [
      '"',
      ']',
      '{',
      ':',
      '\u0000',
      '\ud800',
      '\\',
      'false',
      '5.1',
      '🚏',
    ];
    for (var i = 0; i < 600; i++) {
      final start = random.nextInt(input.length);
      final mutated = input.replaceRange(
        start,
        start + random.nextInt(input.length - start),
        noise[random.nextInt(noise.length)],
      );
      try {
        final pack = UiPack.decode(mutated);
        expect(UiPack.decode(pack.source).source, pack.source);
      } on PackFormatException {
        // Expected. Type casts, range errors and raw parser errors should fail.
      }
    }
  });
}
