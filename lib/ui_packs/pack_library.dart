import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pack.dart';

enum PackOrigin { catalog, local }

enum PackLibraryError implements Exception { full, version, stale, storage }

/// Small, device-only preference records. No pack-controlled preference keys.
abstract interface class PackStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class _Preferences implements PackStore {
  const _Preferences();

  @override
  Future<String?> read(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String? value) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final saved = value == null
          ? await prefs.remove(key)
          : await prefs.setString(key, value);
      if (!saved) throw PackLibraryError.storage;
    } catch (_) {
      // The legacy plugin mutates its cache *before* the platform write.
      await prefs.reload();
      throw PackLibraryError.storage;
    }
  }
}

final class InstalledPack {
  InstalledPack._(this.slot, this.origin, this.pack, this._previous);

  final int slot;
  final PackOrigin origin;
  final UiPack pack;
  final String? _previous;

  bool get canRollBack => _previous != null;

  UiPack previous() {
    final source = _previous;
    if (source == null) throw PackLibraryError.stale;
    final previous = UiPack.decode(source);
    if (previous.id != pack.id || previous.version >= pack.version) {
      throw PackLibraryError.stale;
    }
    return previous;
  }

  // One preference write replaces current and previous together. Compact JSON
  // never contains literal line breaks. Checksum detects damage, not authorship.
  String get _body => '${origin.name}\n${pack.source}\n${_previous ?? ''}';
  late final String _checksum = sha256.convert(utf8.encode(_body)).toString();
  String _encode() => '$_checksum\n$_body';

  // A healthy frame only confirms this exact record. Partial restores and
  // reused slot numbers must never opt the user into a different document.
  String get _confirmed => '$slot:$_checksum';

  static InstalledPack _decode(int slot, String value) {
    if (value.length > 2 * UiPack.maxBytes + 100 || value.indexOf('\n') != 64) {
      throw const FormatException();
    }
    final body = value.substring(65);
    if (sha256.convert(utf8.encode(body)).toString() !=
        value.substring(0, 64)) {
      throw const FormatException();
    }
    final parts = body.split('\n');
    if (parts.length != 3) throw const FormatException();
    final origin = PackOrigin.values.asNameMap()[parts[0]];
    if (origin == null) throw const FormatException();
    return InstalledPack._(
      slot,
      origin,
      UiPack.decode(parts[1]),
      parts[2].isEmpty ? null : parts[2],
    );
  }
}

/// The same installed document may be enabled more than once, even within
/// one frame. A previously painted view, gesture or pending confirmation must
/// not regain authority when the rider switches back. Never persisted.
final class PackActivation {
  PackActivation._(this.entry);

  final InstalledPack entry;
  UiPack get pack => entry.pack;
}

/// Per-controller, deliberately not part of AppSettings or account sync.
/// Serializing activation, acknowledgement and updates prevents a delayed
/// frame from confirming a different install or reviving a removed pack.
class PackLibrary extends ChangeNotifier {
  PackLibrary({PackStore? store}) : _store = store ?? const _Preferences();

  static const maxInstalls = 8;
  static const _prefix = 'ui_packs.v1.';
  static const _selection = '${_prefix}active';
  static const _homeToolbar = '${_prefix}home_toolbar';
  static String _key(int slot) => '${_prefix}slot.$slot';

  final PackStore _store;
  final _slots = <int, InstalledPack>{};
  final _damaged = <int>{};
  PackActivation? _activation;
  Future<void>? _tail;
  Future<void>? _bootstrap;
  bool _disposed = false;
  bool _pending = false;
  bool _loaded = false;
  bool _recovered = false;
  bool? _toolbarHidden;

  InstalledPack? get active => _activation?.entry;
  PackActivation? get activation => _activation;
  bool get recovered => _recovered;
  bool get homeToolbarHidden => _toolbarHidden == true;
  List<InstalledPack> get installed => List.unmodifiable(_slots.values);
  List<int> get damaged => List.unmodifiable(_damaged);

  InstalledPack? find(PackOrigin origin, String id) => _slots.values
      .where((entry) => entry.origin == origin && entry.pack.id == id)
      .firstOrNull;

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = (_tail ?? Future<void>.value()).then((_) async {
      if (_disposed) throw PackLibraryError.stale;
      try {
        return await action();
      } on PackLibraryError {
        rethrow;
      } catch (_) {
        throw PackLibraryError.storage;
      }
    });
    final done = result.then<void>((_) {}, onError: (Object _) {});
    _tail = done;
    done.whenComplete(() {
      if (identical(_tail, done)) _tail = null;
    });
    return result;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Default startup reads one cached preference, no catalog or other slots.
  /// A pending marker is left in place until the host confirms a healthy frame.
  Future<void> restore() => _bootstrap ??= _serial(() async {
    // A catalog deep link can be opened before onboarding finishes. If the
    // rider has opted in during this process, the pending marker is ours, not
    // evidence of an interrupted launch. Keep waiting for the real home frame.
    if (active != null) return;
    try {
      final selected = await _store.read(_selection);
      if (selected == null) return;
      if (selected.length > 70) throw const FormatException();
      final separator = selected.indexOf(':');
      if (separator < 1 || selected.length != separator + 65) {
        throw const FormatException();
      }
      final slot = int.tryParse(selected.substring(0, separator));
      if (slot == null || slot < 0 || slot >= maxInstalls) {
        throw const FormatException();
      }
      final value = await _store.read(_key(slot));
      if (value == null) throw const FormatException();
      final entry = InstalledPack._decode(slot, value);
      if (entry._confirmed != selected) throw const FormatException();
      await _arm(entry);
      _slots[slot] = entry;
    } catch (_) {
      // Corrupt storage or an interrupted first frame must not prevent launch.
      await _reset(recovered: true);
    }
  });

  Future<void> _arm(InstalledPack entry) async {
    // A device preference, not part of the document or activation marker.
    // No additional startup read for people using the original interface.
    if (_toolbarHidden == null) {
      try {
        _toolbarHidden = await _store.read(_homeToolbar) == 'hidden';
      } catch (_) {
        _toolbarHidden = false;
      }
    }
    await _store.write(_selection, '!${entry.slot}');
    _pending = true;
    _activation = PackActivation._(entry);
    _recovered = false;
    _changed();
  }

  /// Only host controls can request this. Do not replace the activation:
  /// that would reset navigation, open cards and live departure polling.
  Future<void> setHomeToolbarHidden(PackActivation attempt, bool hidden) =>
      _serial(() async {
        if (!identical(_activation, attempt) || hidden == homeToolbarHidden) {
          return;
        }
        // Reveal first, even if storage is full. Only hide after saving.
        if (!hidden) {
          _toolbarHidden = false;
          _changed();
        }
        await _store.write(_homeToolbar, hidden ? 'hidden' : null);
        if (hidden) {
          _toolbarHidden = true;
          _changed();
        }
      });

  Future<void> acknowledge(PackActivation attempt) => _serial(() async {
    if (!_pending || !identical(_activation, attempt)) return;
    try {
      await _store.write(_selection, attempt.entry._confirmed);
      _pending = false;
    } catch (_) {
      await _reset(recovered: true);
    }
  });

  Future<void> recover(PackActivation attempt) => _serial(() async {
    if (identical(_activation, attempt)) await _reset(recovered: true);
  });

  Future<void> _reset({bool recovered = false}) async {
    _activation = null;
    _pending = false;
    _recovered = recovered;
    _changed();
    try {
      await _store.write(_selection, null);
    } catch (_) {
      // Remain on the original UI in memory even if the device is full.
      if (!recovered) throw PackLibraryError.storage;
    }
  }

  Future<void> useOriginal({PackActivation? ifCurrent}) => _serial(() async {
    if (ifCurrent == null || identical(_activation, ifCurrent)) await _reset();
  });

  Future<void> load() => _serial(_load);

  Future<void> _load() async {
    if (_loaded) return;
    for (var slot = 0; slot < maxInstalls; slot++) {
      if (_slots.containsKey(slot)) continue;
      try {
        final raw = await _store.read(_key(slot));
        if (raw == null) continue;
        final entry = InstalledPack._decode(slot, raw);
        if (find(entry.origin, entry.pack.id) != null) {
          throw const FormatException();
        }
        _slots[slot] = entry;
      } on FormatException {
        _damaged.add(slot);
      } on PackFormatException {
        _damaged.add(slot);
      } on TypeError {
        _damaged.add(slot);
      }
    }
    _loaded = true;
    _changed();
  }

  Future<InstalledPack> install(UiPack pack, PackOrigin origin) =>
      _serial(() async {
        await _load();
        final old = find(origin, pack.id);
        if (old != null && pack.version <= old.pack.version) {
          throw PackLibraryError.version;
        }
        final slot =
            old?.slot ??
            Iterable<int>.generate(maxInstalls)
                .where((i) => !_slots.containsKey(i) && !_damaged.contains(i))
                .firstOrNull;
        if (slot == null) throw PackLibraryError.full;
        final entry = InstalledPack._(slot, origin, pack, old?.pack.source);
        await _replace(entry);
        return entry;
      });

  Future<void> _replace(InstalledPack next) async {
    final replacingActive = active?.slot == next.slot;
    if (replacingActive) await _store.write(_selection, '!${next.slot}');
    try {
      await _store.write(_key(next.slot), next._encode());
    } catch (_) {
      if (replacingActive && !_pending) {
        await _store.write(_selection, active!._confirmed);
      }
      rethrow;
    }
    _slots[next.slot] = next;
    if (replacingActive) {
      _activation = PackActivation._(next);
      _pending = true;
    }
    _changed();
  }

  Future<void> activate(InstalledPack entry) => _serial(() async {
    _requireCurrent(entry);
    if (!identical(entry, active)) await _arm(entry);
  });

  Future<void> rollBack(InstalledPack entry) => _serial(() async {
    _requireCurrent(entry);
    await _replace(
      InstalledPack._(entry.slot, entry.origin, entry.previous(), null),
    );
  });

  Future<void> remove(InstalledPack entry) => _serial(() async {
    _requireCurrent(entry);
    if (identical(active, entry)) await _reset();
    await _store.write(_key(entry.slot), null);
    _slots.remove(entry.slot);
    _changed();
  });

  Future<void> removeDamaged(int slot) => _serial(() async {
    if (!_damaged.contains(slot)) throw PackLibraryError.stale;
    await _store.write(_key(slot), null);
    _damaged.remove(slot);
    _changed();
  });

  void _requireCurrent(InstalledPack entry) {
    if (!identical(entry, _slots[entry.slot])) throw PackLibraryError.stale;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
