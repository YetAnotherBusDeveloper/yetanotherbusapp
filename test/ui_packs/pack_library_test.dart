import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/models.dart';
import 'package:taiwanbus_flutter/ui_packs/pack_library.dart';

import '../support/ad_test_controller.dart';
import 'fixtures.dart';

class _Memory implements PackStore {
  final data = <String, String>{};
  final reads = <String>[];
  bool failSelection = false;
  bool failSlot = false;
  bool failToolbarRead = false;

  @override
  Future<String?> read(String key) async {
    reads.add(key);
    if (failToolbarRead && key.endsWith('.home_toolbar')) {
      throw StateError('unreadable preference');
    }
    return data[key];
  }

  @override
  Future<void> write(String key, String? value) async {
    if (key.endsWith('.active') ? failSelection : failSlot) {
      throw StateError('full');
    }
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Memory store;
  const local = PackOrigin.local;

  Future<PackLibrary> start({bool studioOnly = false}) async {
    final library = PackLibrary(store: store);
    addTearDown(library.dispose);
    await library.restore(studioOnly: studioOnly);
    return library;
  }

  setUp(() => store = _Memory());

  test(
    'original startup never decodes the shelf; installing is not opting in',
    () async {
      final library = await start();
      expect(store.reads.length, 1);
      expect(store.data, isEmpty);
      await library.install(example('ramble'), local);
      await library.install(example('focus'), local);
      store.reads.clear();
      final again = await start();
      expect(again.active, isNull);
      expect(store.reads.length, 1);
      await again.load();
      expect(again.installed, hasLength(2));
    },
  );

  test(
    'only a healthy activation survives; interruption is not a boot loop',
    () async {
      final library = await start();
      final saved = await library.install(
        example('platform'),
        PackOrigin.catalog,
      );
      await library.activate(saved);
      await library.acknowledge(library.activation!);
      store.reads.clear();
      final again = await start();
      expect(store.reads, [
        'ui_packs.v1.active',
        'ui_packs.v1.slot.${saved.slot}',
        'ui_packs.v1.home_toolbar',
      ]);
      expect(again.active!.pack.id, saved.pack.id);
      // Process dies before the first frame of this launch.
      final fallback = await start();
      expect(fallback.recovered, isTrue);
      expect(fallback.active, isNull);
      await fallback.load();
      expect(fallback.installed.single.pack.name.zh, '月台時計');
      expect((await start()).recovered, isFalse);
    },
  );

  test(
    'a Studio bookmark can manage a selection but cannot confirm a live frame',
    () async {
      const key = 'ui_packs.v1.active';
      final home = await start();
      await home.activate(await home.install(fixture(), local));
      await home.acknowledge(home.activation!);
      final confirmed = store.data[key];
      final studio = await start(studioOnly: true);
      final selection = studio.selection!;
      expect(studio.active, isNull);
      expect(studio.activation, isNull);
      await studio.setHomeToolbarHidden(selection, true);
      await studio.recover(selection);
      expect(store.data[key], confirmed);

      await studio.enterHome(selection);
      final live = studio.activation!;
      expect(live, isNot(same(selection)));
      expect(live.entry, same(selection.entry));
      expect(studio.homeToolbarHidden, isTrue);
      expect(store.data[key], '!${live.entry.slot}');
      await studio.acknowledge(selection);
      await studio.setHomeToolbarHidden(selection, false);
      await studio.useOriginal(ifCurrent: selection);
      expect(studio.activation, same(live));
      expect(studio.homeToolbarHidden, isTrue);
      // Interrupt the first actual home frame, then reopen the same bookmark.
      final interrupted = await start(studioOnly: true);
      expect(interrupted.recovered, isTrue);
      expect(interrupted.selection, isNull);
      expect(store.data[key], isNull);
    },
  );

  test('a failed marker write from Studio never renders a live pack', () async {
    final home = await start();
    await home.activate(await home.install(fixture(), local));
    await home.acknowledge(home.activation!);
    final studio = await start(studioOnly: true);
    store.failSelection = true;
    await studio.enterHome(studio.selection!);
    expect(studio.selection, isNull);
    expect(studio.activation, isNull);
    expect(studio.recovered, isTrue);
  });

  test('a Studio update or removal invalidates a delayed home entry', () async {
    final home = await start();
    await home.activate(await home.install(fixture(), local));
    await home.acknowledge(home.activation!);
    final studio = await start(studioOnly: true);
    final old = studio.selection!;
    final updated = await studio.install(fixture(version: 2), local);
    await studio.enterHome(old);
    expect(studio.active, same(updated));
    expect(studio.activation!.studioOnly, isFalse);
    await studio.acknowledge(studio.activation!);

    final reopened = await start(studioOnly: true);
    final last = reopened.selection!;
    await reopened.remove(last.entry);
    await reopened.enterHome(last);
    expect(reopened.selection, isNull);
    expect(store.data, isEmpty);
  });

  test(
    'home toolbar is a device choice, not a pack field or activation',
    () async {
      final library = await start();
      final one = await library.install(example('ticket'), local);
      final two = await library.install(example('radar'), PackOrigin.catalog);
      await library.activate(one);
      final first = library.activation!;
      await library.acknowledge(first);
      final stored = Map.of(store.data);
      expect(library.homeToolbarHidden, isFalse);
      await library.setHomeToolbarHidden(first, true);
      expect(library.activation, same(first));
      expect(store.data, {...stored, 'ui_packs.v1.home_toolbar': 'hidden'});
      await library.activate(two);
      final second = library.activation!;
      await library.setHomeToolbarHidden(first, false);
      expect(library.homeToolbarHidden, isTrue);
      await library.acknowledge(second);
      final restart = await start();
      expect(restart.active!.pack.source, two.pack.source);
      expect(restart.homeToolbarHidden, isTrue);
      await restart.setHomeToolbarHidden(restart.activation!, false);
      expect(store.data.containsKey('ui_packs.v1.home_toolbar'), isFalse);
      await restart.acknowledge(restart.activation!);
      expect((await start()).homeToolbarHidden, isFalse);
    },
  );

  test(
    'a failing toolbar preference never removes the recovery path',
    () async {
      final library = await start();
      await library.activate(await library.install(example('focus'), local));
      final active = library.activation!;
      await library.acknowledge(active);
      store.failSlot = true;
      await expectLater(
        library.setHomeToolbarHidden(active, true),
        throwsA(PackLibraryError.storage),
      );
      expect(library.homeToolbarHidden, isFalse);
      store.failSlot = false;
      await library.setHomeToolbarHidden(active, true);
      store.failSlot = true;
      await expectLater(
        library.setHomeToolbarHidden(active, false),
        throwsA(PackLibraryError.storage),
      );
      expect(library.homeToolbarHidden, isFalse);
      expect(library.activation, same(active));
      store.failToolbarRead = true;
      final restart = await start();
      expect(restart.homeToolbarHidden, isFalse);
      expect(restart.active!.pack.id, 'yabus.focus');
      expect(restart.recovered, isFalse);
      await restart.useOriginal();
      expect(restart.active, isNull);
    },
  );

  test('a delayed frame cannot activate or quarantine another pack', () async {
    final library = await start();
    final first = await library.install(example('platform'), local);
    final second = await library.install(example('focus'), local);
    await library.activate(first);
    final firstPaint = library.activation!;
    await library.activate(second);
    await library.acknowledge(firstPaint);
    await library.recover(firstPaint);
    expect(library.active, same(second));
    expect((await start()).active, isNull);
  });

  test(
    'an old frame or queued reset cannot act on a re-enabled record',
    () async {
      final library = await start();
      final entry = await library.install(example('ticket'), local);
      await library.activate(entry);
      final first = library.activation!;
      await library.activate(entry);
      expect(library.activation, same(first)); // already active, no new attempt
      await Future.wait([
        library.useOriginal(),
        library.activate(entry),
        library.acknowledge(first),
        library.recover(first),
        library.useOriginal(ifCurrent: first),
      ]);
      expect(library.active, same(entry));
      expect(library.activation, isNot(same(first)));
      expect(library.recovered, isFalse);
      // Neither confirmed nor cleared: an interrupted fresh activation is
      // still quarantined on the next launch.
      final restart = await start();
      expect(restart.active, isNull);
      expect(restart.recovered, isTrue);
    },
  );

  test('restoring a stale selection never activates a reused slot', () async {
    final library = await start();
    final approved = await library.install(example('ramble'), local);
    await library.activate(approved);
    await library.acknowledge(library.activation!);
    final key = store.data.keys.singleWhere((key) => key.endsWith('.active'));
    final selection = store.data[key]!;
    await library.remove(approved);
    final replacement = await library.install(example('focus'), local);
    expect(replacement.slot, approved.slot);
    store.data[key] = selection;
    final again = await start();
    expect(again.active, isNull);
    expect(again.recovered, isTrue);
    expect(store.data.containsKey(key), isFalse);
    await again.load();
    expect(again.installed.single.pack.id, replacement.pack.id);
    expect(again.damaged, isEmpty);
  });

  test(
    'a selection before onboarding survives the deferred first restore',
    () async {
      final library = PackLibrary(store: store);
      addTearDown(library.dispose);
      final entry = await library.install(
        example('platform'),
        PackOrigin.catalog,
      );
      await library.activate(entry);
      await library.restore();
      expect(library.active, same(entry));
      expect(library.recovered, isFalse);
      await library.acknowledge(library.activation!);
      expect((await start()).active!.pack.digest, entry.pack.digest);
    },
  );

  test(
    'updates are isolated by origin, opt-in and rollback keep one previous version',
    () async {
      final library = await start();
      final curated = await library.install(
        example('focus'),
        PackOrigin.catalog,
      );
      await library.activate(curated);
      await library.acknowledge(library.activation!);
      final localCopy = await library.install(
        example('focus', version: 4),
        local,
      );
      expect(library.active, same(curated));
      expect(localCopy.slot, isNot(curated.slot));
      final newer = await library.install(
        example('focus', version: 3),
        PackOrigin.catalog,
      );
      expect(library.active, same(newer));
      expect(newer.previous().source, curated.pack.source);
      expect(library.remove(curated), throwsA(PackLibraryError.stale));
      await library.acknowledge(library.activation!);
      final again = await start();
      await again.load();
      await again.rollBack(again.active!);
      expect(again.active!.pack.version, 2);
      expect(again.active!.canRollBack, isFalse);
      await again.acknowledge(again.activation!);
      expect(again.find(local, 'yabus.focus')!.pack.version, 4);
      await again.remove(again.active!);
      expect(again.active, isNull);
      final after = await start();
      await after.load();
      expect(after.installed.single.origin, local);
    },
  );

  test(
    'overlapping installs serialize and same or lower versions cannot overwrite',
    () async {
      final library = await start();
      final installed = await Future.wait([
        library.install(fixture(), local),
        library.install(fixture(version: 2), local),
        library.install(fixture(version: 3), local),
      ]);
      expect(installed.map((e) => e.slot).toSet(), hasLength(1));
      expect(library.installed.single.previous().version, 2);
      for (final version in [1, 3]) {
        await expectLater(
          library.install(fixture(version: version), local),
          throwsA(PackLibraryError.version),
        );
      }
      expect(library.installed.single.pack.version, 3);
      await library.activate(installed.last);
      await library.recover(library.activation!);
      expect(library.active, isNull);
      expect(library.recovered, isTrue);
    },
  );

  test('bounded shelf never evicts a document to make room', () async {
    final library = await start();
    for (var i = 0; i < PackLibrary.maxInstalls; i++) {
      await library.install(fixture(id: 'rider-$i'), local);
    }
    await expectLater(
      library.install(fixture(), local),
      throwsA(PackLibraryError.full),
    );
    await library.install(fixture(id: 'rider-0', version: 2), local);
    expect(library.installed.length, PackLibrary.maxInstalls);
    await library.remove(library.installed.first);
    await library.install(fixture(), local);
    expect(library.installed.length, PackLibrary.maxInstalls);
  });

  test(
    'damage to a valid-looking current document is quarantined per slot',
    () async {
      final library = await start();
      final bad = await library.install(fixture(), local);
      await library.install(example('focus'), local);
      await library.activate(bad);
      await library.acknowledge(library.activation!);
      final badKey = store.data.keys.firstWhere(
        (key) => key.endsWith('slot.${bad.slot}'),
      );
      store.data[badKey] = store.data[badKey]!.replaceFirst('Rider', 'Edited');
      final again = await start();
      expect(again.active, isNull);
      expect(again.recovered, isTrue);
      await again.load();
      expect(again.installed.single.pack.id, 'yabus.focus');
      expect(again.damaged, [bad.slot]);
      await again.removeDamaged(bad.slot);
      expect(store.data.containsKey(badKey), isFalse);
      expect(again.installed, hasLength(1));
    },
  );

  test('an unsuccessful write cannot replace data or trap the user', () async {
    final library = await start();
    final original = await library.install(fixture(), local);
    await library.activate(original);
    await library.acknowledge(library.activation!);
    store.failSlot = true;
    await expectLater(
      library.install(fixture(version: 2), local),
      throwsA(PackLibraryError.storage),
    );
    expect(library.active, same(original));
    final restart = await start();
    expect(restart.active!.pack.version, 1);
    store.failSelection = true;
    await restart.acknowledge(restart.activation!);
    expect(restart.active, isNull);
    expect(restart.recovered, isTrue);
    expect((await start()).active, isNull);
    await expectLater(library.useOriginal(), throwsA(PackLibraryError.storage));
    expect(library.active, isNull);
  });

  test(
    'actual preferences keep original layout, favorites and sync times intact',
    () async {
      final existing = {
        'app_settings': jsonEncode({
          'homeLayout': 'classic',
          'hasCompletedOnboarding': true,
        }),
        'favorite_groups': jsonEncode({'one': []}),
        'app_settings_last_modified_at_ms': 1234,
        'favorite_groups_last_modified_at_ms': 5678,
        'home_auto_update': false,
      };
      SharedPreferences.setMockInitialValues(existing);
      final controller = await createAdTestController();
      addTearDown(controller.dispose);
      await controller.initializeForFirstFrame();
      final library = controller.uiPacks;
      final entry = await library.install(fixture(), local);
      await library.activate(entry);
      await library.acknowledge(library.activation!);
      final again = await createAdTestController();
      addTearDown(again.dispose);
      await again.initializeForFirstFrame();
      expect(again.settings.homeLayout, HomeLayout.classic);
      expect(again.uiPacks.active!.pack.id, entry.pack.id);
      expect(again.favoritesReady, isFalse);
      await again.uiPacks.useOriginal();
      await again.uiPacks.remove(again.uiPacks.installed.single);
      final prefs = await SharedPreferences.getInstance();
      for (final entry in existing.entries) {
        expect(prefs.get(entry.key), entry.value);
      }
    },
  );
}
