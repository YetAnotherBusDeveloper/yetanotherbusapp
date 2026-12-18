import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taiwanbus_flutter/core/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/shared_preferences');
  const groups = 'flutter.favorite_groups';
  const kinds = 'flutter.favorite_group_kinds';
  const timestamp = 'flutter.favorite_groups_last_modified_at_ms';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late StorageService storage;
  final disk = <String, Object>{};
  String? reject;
  var throwError = false;
  Completer<void>? blocked;
  Completer<void>? started;
  Completer<void>? afterPayload;
  Completer<void>? payloadCommitted;

  setUp(() {
    disk.clear();
    SharedPreferences.resetStatic();
    storage = StorageService();
    reject = null;
    throwError = false;
    blocked = null;
    started = null;
    afterPayload = null;
    payloadCommitted = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAll') return Map.of(disk);
      final args = call.arguments as Map;
      final key = args['key'] as String;
      if (key == reject) {
        started?.complete();
        await blocked?.future;
        if (throwError) throw PlatformException(code: 'rejected');
        return false;
      }
      disk[key] = args['value'] as Object;
      if (key == groups && afterPayload != null) {
        payloadCommitted!.complete();
        await afterPayload!.future;
      }
      return true;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    SharedPreferences.resetStatic();
  });

  for (final mode in ['false', 'throw']) {
    test('a failed favorites write ($mode) cannot poison the cache', () async {
      await storage.saveFavoriteGroups({'上學': []}, modifiedAtMs: 1);
      throwError = mode == 'throw';
      reject = groups;
      await expectLater(
        storage.saveFavoriteGroups({'回家': []}, modifiedAtMs: 2),
        throwsA(anything),
      );
      expect((await storage.loadFavoriteGroups()).keys, ['上學']);
      expect(disk[timestamp], 1);
      reject = kinds;
      await expectLater(storage.saveFavoriteGroupKinds({}), throwsA(anything));
      expect(disk.containsKey(kinds), isFalse);
    });

    test('the timestamp ($mode) cannot undo committed favorites', () async {
      throwError = mode == 'throw';
      reject = timestamp;
      await storage.saveFavoriteGroups({'上學': []}, modifiedAtMs: 1);
      SharedPreferences.resetStatic();
      expect((await storage.loadFavoriteGroups()).keys, ['上學']);
      reject = null;
      await storage.saveFavoriteGroups({'回家': []}, modifiedAtMs: 2);
      expect(disk[timestamp], 2);
    });
  }

  test('a pending cache value cannot suppress the committed clock', () async {
    await storage.saveFavoriteGroups({'Old': []}, modifiedAtMs: 1);
    afterPayload = Completer<void>();
    payloadCommitted = Completer<void>();
    final first = storage.saveFavoriteGroups({'New': []}, modifiedAtMs: 2);
    await payloadCommitted!.future;
    reject = groups;
    blocked = Completer<void>();
    final pending = expectLater(
      storage.saveFavoriteGroups({'Rejected': []}, modifiedAtMs: 3),
      throwsStateError,
    );
    await Future<void>.delayed(Duration.zero);
    afterPayload!.complete();
    await first;
    blocked!.complete();
    await pending;
    SharedPreferences.resetStatic();
    expect((await storage.loadFavoriteGroups()).keys, ['New']);
    expect(await storage.loadFavoriteGroupsLastModifiedAtMs(), 2);
  });

  test('a late failed timestamp cannot overwrite a newer save', () async {
    reject = timestamp;
    throwError = true;
    blocked = Completer<void>();
    started = Completer<void>();
    final first = storage.saveFavoriteGroups({'上學': []}, modifiedAtMs: 1);
    await started!.future;
    reject = null;
    await storage.saveFavoriteGroups({'回家': []}, modifiedAtMs: 2);
    blocked!.complete();
    await first;
    SharedPreferences.resetStatic();
    expect((await storage.loadFavoriteGroups()).keys, ['回家']);
    expect(disk[timestamp], 2);
  });
}
