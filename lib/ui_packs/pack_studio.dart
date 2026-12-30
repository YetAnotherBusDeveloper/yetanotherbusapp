import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/bus_app.dart';
import '../core/app_routes.dart';
import '../l10n/app_localizations.dart';
import '../screens/feedback_screen.dart';
import '../widgets/transit_drawer.dart';
import '../widgets/transit_navigation.dart';
import 'pack.dart';
import 'pack_catalog.dart';
import 'pack_editor.dart';
import 'pack_files.dart';
import 'pack_library.dart';
import 'pack_messages.dart';
import 'pack_sample.dart';
import 'pack_search.dart';
import 'pack_station.dart';
import 'pack_theme.dart';
import 'pack_widgets.dart';
import 'route_sample.dart';
import 'transit_actions.dart';

part 'pack_preview.dart';

enum _Filter {
  all,
  arrivals,
  route,
  search,
  station,
  multiPage,
  timed,
  noFavorites,
}

Future<void> openPackStudio(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    settings: const RouteSettings(name: AppRoutes.uiPacks),
    builder: (_) => const PackStudioScreen(),
  ),
);

void _preview(
  BuildContext context,
  UiPack pack,
  PackOrigin origin, {
  InstalledPack? rollback,
  bool converted = false,
  String? release,
}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: release == null
          ? null
          : RouteSettings(name: AppRoutes.packPath(release)),
      builder: (_) => _PackPreview(
        pack: pack,
        origin: origin,
        rollback: rollback,
        converted: converted,
        release: release,
      ),
    ),
  );
}

void _edit(
  BuildContext context, {
  UiPack? from,
  bool update = false,
  bool importJson = false,
  String? initialSource,
}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => PackEditorScreen(
        from: from,
        update: update,
        startWithJson: importJson,
        initialSource: initialSource,
        onPreview: (pack, converted) =>
            _preview(context, pack, PackOrigin.local, converted: converted),
      ),
    ),
  );
}

Future<bool> _confirmRemoval(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(l10n.packRemove),
          content: Text(l10n.packRemoveHint),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.packRemove),
            ),
          ],
        ),
      ) ??
      false;
}

class PackStudioScreen extends StatefulWidget {
  const PackStudioScreen({super.key, this.release});

  final String? release;

  @override
  State<PackStudioScreen> createState() => _PackStudioScreenState();
}

class _PackStudioScreenState extends State<PackStudioScreen> {
  late final PackLibrary _library = AppControllerScope.read(context).uiPacks;
  Future<PackCatalog>? _loading;
  List<String> _priorThemes = const [];
  bool _priorUnavailable = false;
  _Filter _filter = _Filter.all;

  String _filterName(AppLocalizations l10n, _Filter filter) => switch (filter) {
    _Filter.all => l10n.commonAll,
    _Filter.arrivals => l10n.packDepartures,
    _Filter.route => l10n.packRoute,
    _Filter.search => l10n.packSearch,
    _Filter.station => l10n.packStation,
    _Filter.multiPage => l10n.packMultiple,
    _Filter.timed => l10n.packTimed,
    _Filter.noFavorites => l10n.packIndependent,
  };

  bool _matches(UiPack pack) => switch (_filter) {
    _Filter.all => true,
    _Filter.arrivals => pack.hasDepartures,
    _Filter.route => pack.route != null,
    _Filter.search => pack.search != null,
    _Filter.station => pack.station != null,
    _Filter.multiPage => pack.pages.length > 1,
    _Filter.timed => pack.timeChanges.isNotEmpty,
    _Filter.noFavorites => !pack.usesFavorites,
  };

  Future<void> _help() async {
    final l10n = AppLocalizations.of(context);
    final bundle = DefaultAssetBundle.of(context);
    final copy = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(l10n.packGuide),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Text(l10n.packGuideUse),
            Text(l10n.packGuideSubmit),
            Text(l10n.packGuideAI),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.commonClose),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.copy_rounded),
            onPressed: () => Navigator.pop(context, true),
            label: Text(l10n.packCopyBrief),
          ),
        ],
      ),
    );
    if (!mounted || copy != true) return;
    try {
      // A static, tested spec and synthetic example only. No personal data or
      // installed source is sent to any external AI service.
      final brief = await bundle.loadString('docs/ui-packs/author-brief.md');
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: brief));
      if (mounted) packNotice(context, l10n.packBriefCopied);
    } catch (_) {
      if (mounted) packNotice(context, l10n.packCopyError);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loading ??= _load(DefaultAssetBundle.of(context));
  }

  Future<PackCatalog> _load(AssetBundle bundle) async {
    final storage = AppControllerScope.read(context).storage;
    await _library.load();
    try {
      _priorThemes = await storage.loadPriorThemeSources();
      _priorUnavailable = false;
    } catch (_) {
      // An optional archive must never block access to current releases.
      _priorThemes = const [];
      _priorUnavailable = true;
    }
    return PackCatalog.load(bundle);
  }

  Future<void> _choosePriorTheme() async {
    final l10n = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final titles = <String>[];
    for (final source in _priorThemes) {
      try {
        titles.add(PackImport.parse(source).pack.name.inLanguage(language));
      } on PackFormatException catch (error) {
        titles.add(validationMessage(l10n, error));
      }
      if (titles.length % 4 == 0) await Future<void>.delayed(Duration.zero);
    }
    if (!mounted) return;
    final index = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.packPriorThemes),
        children: [
          for (final (i, title) in titles.indexed)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, i),
              child: Text('${i + 1} · $title'),
            ),
        ],
      ),
    );
    if (index == null || !mounted) return;
    final source = _priorThemes[index];
    if (source.length > UiPack.maxBytes) {
      packNotice(context, l10n.packLimit);
      return;
    }
    _edit(context, importJson: true, initialSource: source);
  }

  Future<void> _change(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (mounted) packFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PackCatalog>(
    future: _loading,
    builder: (context, snapshot) {
      if (widget.release case final release?) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        final pack = snapshot.data?.resolve(release);
        if (pack != null) {
          return _PackPreview(
            pack: pack,
            release: release,
            origin: PackOrigin.catalog,
            converted: false,
          );
        }
      }
      return _studio(context, snapshot);
    },
  );

  Widget _studio(BuildContext context, AsyncSnapshot<PackCatalog> snapshot) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.packStudio),
        actions: [
          PopupMenuButton<_Filter>(
            tooltip: l10n.packFilter,
            initialValue: _filter,
            icon: Icon(
              _filter == _Filter.all
                  ? Icons.filter_list_rounded
                  : Icons.filter_alt_rounded,
            ),
            onSelected: (value) => setState(() => _filter = value),
            itemBuilder: (_) => [
              for (final filter in _Filter.values)
                PopupMenuItem(
                  value: filter,
                  child: Text(_filterName(l10n, filter)),
                ),
            ],
          ),
          IconButton(
            tooltip: l10n.packGuide,
            onPressed: _help,
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: ListenableBuilder(
              listenable: _library,
              builder: (context, _) => _shelf(context, snapshot),
            ),
          ),
        ),
      ),
    );
  }

  Widget _shelf(BuildContext context, AsyncSnapshot<PackCatalog> snapshot) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final activation = _library.activation;
    final active = activation?.entry;
    final available = <_PackCard>[];
    for (final pack in snapshot.data?.packs ?? const <UiPack>[]) {
      if (!_matches(pack)) continue;
      final installed = _library.find(PackOrigin.catalog, pack.id);
      if (installed != null && installed.pack.version >= pack.version) continue;
      available.add(
        _PackCard(
          pack: pack,
          origin: PackOrigin.catalog,
          release: pack.digest,
          badge: installed == null
              ? l10n.packPreview
              : l10n.packUpdateAvailable,
        ),
      );
    }
    final installed = _library.installed
        .where((item) => _matches(item.pack))
        .toList();
    return ListView(
      // A newly installed/updated release moves from the increasingly long
      // catalog to the shelf. Don't leave the rider at an obsolete offset.
      key: ValueKey((_filter, Object.hashAll(installed))),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        if (widget.release != null && snapshot.hasData) ...[
          Text(l10n.packReleaseMissing, style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
        ],
        if (_library.recovered) ...[
          Text(
            l10n.packRecoverNote,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.error),
          ),
          const SizedBox(height: 12),
        ],
        Material(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      color: colors.primary,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Text(l10n.packInUse, style: theme.textTheme.labelLarge),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  active?.pack.name.inLanguage(
                        Localizations.localeOf(context).languageCode,
                      ) ??
                      l10n.packOriginal,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (activation != null) ...[
                  TextButton.icon(
                    onPressed: () => _change(
                      () => _library.useOriginal(ifCurrent: activation),
                    ),
                    icon: const Icon(Icons.settings_backup_restore_rounded),
                    label: Text(l10n.packRestore),
                  ),
                  SwitchListTile(
                    key: const ValueKey('pack-toolbar-setting'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.packShowToolbar),
                    subtitle: Text(l10n.packToolbarHint),
                    value: !_library.homeToolbarHidden,
                    onChanged: (show) => _change(
                      () => _library.setHomeToolbarHidden(activation, !show),
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 6),
                  Text(l10n.packStudioHint, style: theme.textTheme.bodyMedium),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('pack-create'),
                      onPressed: () => _edit(context),
                      icon: const Icon(Icons.add_rounded),
                      label: Text(l10n.packNew),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('pack-import'),
                      onPressed: () => _edit(context, importJson: true),
                      icon: const Icon(Icons.data_object_rounded),
                      label: Text(l10n.packImport),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (_filter != _Filter.all)
          Align(
            alignment: Alignment.centerLeft,
            child: InputChip(
              label: Text(_filterName(l10n, _filter)),
              onDeleted: () => setState(() => _filter = _Filter.all),
            ),
          ),
        if (snapshot.hasData && installed.isEmpty && available.isEmpty)
          Text(l10n.packNoMatches),
        if (_priorThemes.isNotEmpty)
          ListTile(
            key: const ValueKey('pack-prior-themes'),
            leading: const Icon(Icons.history_rounded),
            title: Text(l10n.packPriorThemes),
            subtitle: Text(l10n.packPriorHint),
            onTap: _choosePriorTheme,
          ),
        if (installed.isNotEmpty || _library.damaged.isNotEmpty) ...[
          const SizedBox(height: 24),
          _Heading(l10n.packShelf),
          if (installed.isNotEmpty)
            _Cards([
              for (final entry in installed)
                _PackCard(
                  pack: entry.pack,
                  origin: entry.origin,
                  release:
                      entry.origin == PackOrigin.catalog &&
                          snapshot.data?.resolve(entry.pack.digest) != null
                      ? entry.pack.digest
                      : null,
                  badge: identical(entry, active)
                      ? l10n.packInUse
                      : l10n.packOnDevice,
                ),
            ]),
          for (final slot in _library.damaged)
            ListTile(
              leading: const Icon(Icons.warning_amber_rounded),
              title: Text(l10n.packDamaged),
              trailing: IconButton(
                tooltip: l10n.packRemove,
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (await _confirmRemoval(context) && mounted) {
                    await _change(() => _library.removeDamaged(slot));
                  }
                },
              ),
            ),
        ],
        if (available.isNotEmpty) ...[
          const SizedBox(height: 24),
          _Heading(l10n.packCatalog),
          Text(l10n.packCatalogHint, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          _Cards(available),
        ],
        if (snapshot.connectionState == ConnectionState.waiting)
          const Padding(
            padding: EdgeInsets.all(24),
            child: LinearProgressIndicator(),
          ),
        if (_priorUnavailable ||
            snapshot.hasError ||
            snapshot.data?.incomplete == true) ...[
          const SizedBox(height: 20),
          Text(l10n.packLoadError),
          TextButton(
            onPressed: () => setState(
              () => _loading = _load(DefaultAssetBundle.of(context)),
            ),
            child: Text(l10n.commonRetry),
          ),
        ],
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
  );
}

class _Cards extends StatelessWidget {
  const _Cards(this.cards);
  final List<_PackCard> cards;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      return Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [
          for (final card in cards)
            SizedBox(
              width: width >= 680 ? (width - 14) / 2 : width,
              child: card,
            ),
        ],
      );
    },
  );
}

class _PackCard extends StatelessWidget {
  const _PackCard({
    required this.pack,
    required this.origin,
    required this.badge,
    this.release,
  });

  final UiPack pack;
  final PackOrigin origin;
  final String badge;
  final String? release;

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    final scheme = pack.theme.colors(theme);
    final l10n = AppLocalizations.of(context);
    final source = origin == PackOrigin.local
        ? l10n.packLocal
        : release == null
        ? l10n.packPreviouslyBundled
        : l10n.packBundled;
    return Semantics(
      button: true,
      child: Material(
        color: scheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: InkWell(
          key: ValueKey('pack-card-${origin.name}-${pack.id}'),
          onTap: () => _preview(context, pack, origin, release: release),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Ink(
                color: scheme.primary,
                child: CustomPaint(
                  painter: TrackPattern(scheme.onPrimary.withValues(alpha: .2)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$source  /  v${pack.version}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          pack.name.inLanguage(language),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (pack.description case final description?) ...[
                      Text(
                        description.inLanguage(language),
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (pack.route != null || pack.arrival != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          [
                            if (pack.route != null) l10n.packRoute,
                            if (pack.arrival != null) l10n.packArrival,
                          ].join(' · '),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${l10n.packPages(pack.pages.length)} · ${pack.author}',
                            style: theme.textTheme.labelMedium,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            badge,
                            textAlign: TextAlign.end,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        Icon(Icons.chevron_right, color: scheme.primary),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
