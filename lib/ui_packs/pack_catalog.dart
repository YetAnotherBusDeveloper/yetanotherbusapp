import 'package:flutter/services.dart';

import 'pack.dart';

/// Releases are the distribution channel for the reviewed collection. No
/// remote URL, authentication or cached catalog is needed at app launch.
class PackCatalog {
  const PackCatalog._(this.packs, this.incomplete);

  final List<UiPack> packs;
  final bool incomplete;

  /// Never resolve a public link against private or previously installed files.
  UiPack? resolve(String release) =>
      packs.where((pack) => pack.digest == release).firstOrNull;

  static Future<PackCatalog> load(AssetBundle bundle) async {
    final manifest = await AssetManifest.loadFromAssetBundle(bundle);
    final paths =
        manifest
            .listAssets()
            .where(
              (path) =>
                  path.startsWith('assets/ui_packs/') && path.endsWith('.json'),
            )
            .toList()
          ..sort();
    final packs = <String, UiPack>{};
    var incomplete = paths.isEmpty;
    for (final path in paths) {
      try {
        final pack = UiPack.decode(await bundle.loadString(path));
        if (packs.containsKey(pack.id)) {
          incomplete = true;
        } else {
          packs[pack.id] = pack;
        }
      } catch (_) {
        // One damaged asset must not prevent using/removing the others.
        incomplete = true;
      }
    }
    return PackCatalog._(List.unmodifiable(packs.values), incomplete);
  }
}
