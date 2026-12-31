import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiwanbus_flutter/core/app_routes.dart';
import 'package:taiwanbus_flutter/ui_packs/pack.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_catalog.dart';

import '../../tool/build_ui_pack_marketplace.dart' as publisher;
import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a changed release requires a version bump, not a renamed file', () {
    final previous = fixture(version: 3);
    final edited = UiPack.decode(
      previous.source.replaceFirst('Rider', 'Reader'),
    );
    for (final next in [edited, fixture(version: 2)]) {
      expect(
        () => publisher.checkVersions([previous], [next]),
        throwsStateError,
      );
    }
    publisher.checkVersions(
      [previous],
      [UiPack.decode('  ${previous.source} ')],
    );
    publisher.checkVersions([previous], [fixture(version: 4)]);
    publisher.checkVersions([previous], [fixture(id: 'new.pack')]);
    publisher.checkVersions([previous], []);
  });

  test(
    'every public download opens the exact bundled revision in both languages',
    () async {
      final approved = await PackCatalog.load(rootBundle);
      final files = publisher.marketplaceFiles(approved.packs);
      expect(publisher.marketplaceFiles(approved.packs), files);
      final index = jsonDecode(files['index.json']!) as Map;
      expect(index['schema'], UiPack.schema);
      final releases = index['releases'] as List;
      expect(releases, hasLength(approved.packs.length));
      for (final release in releases) {
        final source = files[release['file']]!;
        final received = UiPack.decode(source);
        final intent = parseAppRoute(release['preview'] as String);
        expect(intent.kind, AppRouteKind.uiPacks);
        expect(intent.packRelease, received.digest);
        expect(approved.resolve(intent.packRelease!)!.source, source);
        expect(release['file'], '${received.digest}.json');
        expect(release['sha256'], received.digest);
        expect(release['bytes'], utf8.encode(source).length);
        expect(release['usesFavorites'], received.usesFavorites);
        expect(release['liveDepartures'], received.hasDepartures);
        expect(
          release['transitActions'],
          received.transitActions.map((a) => a.name),
        );
        expect(
          (release['surfaces'] as List).contains('route'),
          received.route != null,
        );
        expect(
          (release['surfaces'] as List).contains('arrival'),
          received.arrival != null,
        );
        for (final lang in ['index.html', 'en.html']) {
          expect(files[lang], contains('href="${release['preview']}"'));
          expect(files[lang], contains('href="${release['file']}"'));
        }
      }
      expect(
        files['author-brief.md'],
        await rootBundle.loadString('docs/ui-packs/author-brief.md'),
      );
      expect(files['pack-v1.schema.json'], isNotEmpty);
      for (final path in ['/marketplace/', '/marketplace/en']) {
        expect(parseAppRoute(path).location, AppRoutes.uiPacks);
      }
    },
  );

  test(
    'publisher treats names as text, and inspects even hidden nested controls',
    () {
      final draft =
          document(
              blocks: [
                {'type': 'text', 'bind': 'regions.count'},
                {
                  'type': 'panel',
                  'when': 'time:06:00-07:00',
                  'blocks': [
                    {
                      'type': 'actions',
                      'items': ['map', 'nearby'],
                    },
                  ],
                },
              ],
            )
            ..['name'] = '<bus> & “rail”'
            ..['author'] = 'A & B'
            ..['description'] = 'Try <em> as plain text';
      final pack = UiPack.decode(jsonEncode(draft));
      final files = publisher.marketplaceFiles([pack]);
      for (final name in ['index.html', 'en.html']) {
        final html = files[name]!;
        expect(html, contains('&lt;bus&gt; &amp;'));
        expect(html, contains('A &amp; B'));
        expect(html, isNot(contains('<em>')));
        expect(html, isNot(contains('<script')));
        expect(html, contains("default-src 'none'"));
      }
      final entry =
          (jsonDecode(files['index.json']!)['releases'] as List).single;
      expect(entry['shortcuts'], ['map', 'nearby']);
      expect(entry['bindings'], ['regions.count']);
      expect(entry['timeChanges'], ['06:00', '07:00']);
      expect(entry['name']['en'], draft['name']);
    },
  );

  test(
    'empty collections, duplicate IDs and excessive catalogs are rejected',
    () {
      for (final packs in <List<UiPack>>[
        [],
        [fixture(), fixture(version: 2)],
        [for (var i = 0; i < 33; i++) fixture(id: 'pack-$i')],
      ]) {
        expect(() => publisher.marketplaceFiles(packs), throwsStateError);
      }
    },
  );
}
