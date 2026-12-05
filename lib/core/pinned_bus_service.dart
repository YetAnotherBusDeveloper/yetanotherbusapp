import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class PinnedBus {
  const PinnedBus({
    required this.provider,
    required this.routeKey,
    required this.vehicleId,
    required this.pinnedAtMs,
    required this.expiresAtMs,
    this.pathId,
    this.routeName,
  });

  final String provider;
  final int routeKey;
  final String vehicleId;
  final int? pathId;
  final String? routeName;
  final int pinnedAtMs;
  final int expiresAtMs;

  String get normalizedVehicleId => normalizeBusVehicleId(vehicleId) ?? '';

  DateTime get pinnedAt => DateTime.fromMillisecondsSinceEpoch(pinnedAtMs);

  DateTime get expiresAt => DateTime.fromMillisecondsSinceEpoch(expiresAtMs);

  bool isExpiredAt(DateTime now) => now.millisecondsSinceEpoch >= expiresAtMs;

  Duration remainingAt(DateTime now) {
    final remainingMs = expiresAtMs - now.millisecondsSinceEpoch;
    if (remainingMs <= 0) {
      return Duration.zero;
    }
    return Duration(milliseconds: remainingMs);
  }

  bool matchesRoute({required String provider, required int routeKey}) {
    return this.provider.trim().toLowerCase() ==
            provider.trim().toLowerCase() &&
        this.routeKey == routeKey;
  }

  bool matchesVehicle({
    required String provider,
    required int routeKey,
    required String vehicleId,
  }) {
    final normalized = normalizeBusVehicleId(vehicleId);
    if (normalized == null || normalized.isEmpty) {
      return false;
    }
    return matchesRoute(provider: provider, routeKey: routeKey) &&
        normalizedVehicleId == normalized;
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'provider': provider,
      'routeKey': routeKey,
      'vehicleId': vehicleId,
      if (pathId != null) 'pathId': pathId,
      if (routeName != null && routeName!.trim().isNotEmpty)
        'routeName': routeName!.trim(),
      'pinnedAtMs': pinnedAtMs,
      'expiresAtMs': expiresAtMs,
    };
  }

  static PinnedBus? fromJson(Map<String, dynamic> json) {
    final provider = (json['provider'] as String?)?.trim() ?? '';
    final routeKey = (json['routeKey'] as num?)?.toInt();
    final vehicleId = (json['vehicleId'] as String?)?.trim() ?? '';
    final normalized = normalizeBusVehicleId(vehicleId);
    final pinnedAtMs = (json['pinnedAtMs'] as num?)?.toInt();
    final expiresAtMs = (json['expiresAtMs'] as num?)?.toInt();
    if (provider.isEmpty ||
        routeKey == null ||
        routeKey <= 0 ||
        normalized == null ||
        normalized.isEmpty ||
        pinnedAtMs == null ||
        expiresAtMs == null) {
      return null;
    }
    return PinnedBus(
      provider: provider,
      routeKey: routeKey,
      vehicleId: vehicleId,
      pathId: (json['pathId'] as num?)?.toInt(),
      routeName: (json['routeName'] as String?)?.trim(),
      pinnedAtMs: pinnedAtMs,
      expiresAtMs: expiresAtMs,
    );
  }
}

class PinnedBusService {
  const PinnedBusService();

  static const String storageKey = 'pinned_buses_v1';
  static const Duration defaultTtl = Duration(hours: 2);

  Future<List<PinnedBus>> loadAll({DateTime? now}) async {
    final currentTime = now ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      return const <PinnedBus>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        await prefs.remove(storageKey);
        return const <PinnedBus>[];
      }

      final active = <PinnedBus>[];
      var changed = false;
      for (final entry in decoded) {
        if (entry is! Map) {
          changed = true;
          continue;
        }
        final parsed = PinnedBus.fromJson(Map<String, dynamic>.from(entry));
        if (parsed == null || parsed.isExpiredAt(currentTime)) {
          changed = true;
          continue;
        }
        active.add(parsed);
      }

      if (changed) {
        await _writeList(prefs, active);
      }
      return List<PinnedBus>.unmodifiable(active);
    } catch (_) {
      await prefs.remove(storageKey);
      return const <PinnedBus>[];
    }
  }

  Future<List<PinnedBus>> loadForRoute({
    required String provider,
    required int routeKey,
    DateTime? now,
  }) async {
    final all = await loadAll(now: now);
    return List<PinnedBus>.unmodifiable(
      all.where(
        (entry) => entry.matchesRoute(provider: provider, routeKey: routeKey),
      ),
    );
  }

  Future<PinnedBus?> pinBus({
    required String provider,
    required int routeKey,
    required String vehicleId,
    int? pathId,
    String? routeName,
    DateTime? now,
    Duration ttl = defaultTtl,
  }) async {
    final trimmedVehicleId = vehicleId.trim();
    final normalized = normalizeBusVehicleId(trimmedVehicleId);
    if (provider.trim().isEmpty ||
        routeKey <= 0 ||
        normalized == null ||
        normalized.isEmpty) {
      return null;
    }

    final currentTime = now ?? DateTime.now();
    final current = List<PinnedBus>.from(await loadAll(now: currentTime));
    current.removeWhere(
      (entry) => entry.matchesVehicle(
        provider: provider,
        routeKey: routeKey,
        vehicleId: trimmedVehicleId,
      ),
    );

    final pinned = PinnedBus(
      provider: provider.trim(),
      routeKey: routeKey,
      vehicleId: trimmedVehicleId,
      pathId: pathId,
      routeName: routeName?.trim(),
      pinnedAtMs: currentTime.millisecondsSinceEpoch,
      expiresAtMs: currentTime.add(ttl).millisecondsSinceEpoch,
    );
    current.insert(0, pinned);

    final prefs = await SharedPreferences.getInstance();
    await _writeList(prefs, current);
    return pinned;
  }

  Future<void> unpinBus({
    required String provider,
    required int routeKey,
    required String vehicleId,
    DateTime? now,
  }) async {
    final currentTime = now ?? DateTime.now();
    final current = List<PinnedBus>.from(await loadAll(now: currentTime));
    final beforeCount = current.length;
    current.removeWhere(
      (entry) => entry.matchesVehicle(
        provider: provider,
        routeKey: routeKey,
        vehicleId: vehicleId,
      ),
    );
    if (current.length == beforeCount) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await _writeList(prefs, current);
  }

  Future<void> _writeList(
    SharedPreferences prefs,
    List<PinnedBus> items,
  ) async {
    if (items.isEmpty) {
      await prefs.remove(storageKey);
      return;
    }
    await prefs.setString(
      storageKey,
      jsonEncode(items.map((entry) => entry.toJson()).toList()),
    );
  }
}
