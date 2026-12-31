part of 'pack_studio.dart';

enum _Tool { copy, link, share, remix, edit, rollback, remove, report }

enum _Choice { install, use }

/// No live services are mounted inside a preview. Both the action delegate and
/// the data island are replaced, not just hidden behind IgnorePointer.
class _PackPreview extends StatefulWidget {
  const _PackPreview({
    required this.pack,
    required this.origin,
    required this.converted,
    this.rollback,
    this.release,
  });

  final UiPack pack;
  final PackOrigin origin;
  final bool converted;
  final InstalledPack? rollback;
  final String? release;

  @override
  State<_PackPreview> createState() => _PackPreviewState();
}

class _PackPreviewState extends State<_PackPreview> {
  late final PackLibrary _library = AppControllerScope.read(context).uiPacks;
  bool _empty = false;
  int? _minute;
  Brightness? _brightness;
  bool _busy = false;
  bool? _healthy;
  bool _failedSurface = false;

  UiPack get pack => widget.pack;
  InstalledPack? get _installed => _library.find(widget.origin, pack.id);
  bool get _same => _installed?.pack.source == pack.source;
  bool get _active => _same && identical(_library.selection?.entry, _installed);
  bool get _update =>
      _installed != null && _installed!.pack.version < pack.version;
  bool get _conflict =>
      widget.rollback == null && _installed != null && !_same && !_update;

  void _sampleAction(PackAction action) {
    if (action == PackAction.search && pack.search != null) {
      _showSurface(PackSearchPreview(pack: pack));
      return;
    }
    final l10n = AppLocalizations.of(context);
    packNotice(context, l10n.packPreviewOnly(action.label(l10n)));
  }

  void _showSurface(Widget preview) {
    final brightness = _brightness ?? Theme.of(context).brightness;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Theme(
          data: ThemeData(brightness: brightness),
          child: preview,
        ),
      ),
    );
  }

  String _primary(AppLocalizations l10n) {
    if (widget.rollback != null) return l10n.packRollBack;
    if (_conflict) return l10n.packFork;
    if (_active) return l10n.packRestore;
    if (_same) return l10n.packApply;
    if (_update) return l10n.packUpdate;
    return l10n.packInstallUse;
  }

  Future<_Choice?> _review({bool info = false}) {
    final l10n = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final old = _installed;
    final shortcuts = pack.nativeShortcuts;
    final rowActions = pack.transitActions;
    final newActions = old == null
        ? const <TransitAction>{}
        : rowActions.difference(old.pack.transitActions);
    final added = old == null
        ? const <PackAction>{}
        : shortcuts.difference(old.pack.nativeShortcuts);
    String labels(Set<PackAction> actions) =>
        actions.map((action) => action.label(l10n)).join(' · ');
    final replacing = _update && identical(old, _library.selection?.entry);
    final newAccess =
        old != null &&
        !_same &&
        ((!old.pack.usesFavorites && pack.usesFavorites) ||
            (!old.pack.hasDepartures && pack.hasDepartures));
    final canInstallOnly = !_same && !replacing && widget.rollback == null;
    final version = old != null && !_same
        ? 'v${old.pack.version} → v${pack.version}'
        : 'v${pack.version}';
    final access = pack.hasDepartures
        ? l10n.packAccessLive
        : pack.usesFavorites
        ? l10n.packAccessCount
        : l10n.packAccessNone;
    return showDialog<_Choice>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(info ? l10n.packDetails : l10n.packReview),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              pack.name.inLanguage(language),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text('${pack.id} · $version'),
            Text('${l10n.packAuthor}: ${pack.author}'),
            if (old != null && old.pack.author != pack.author)
              Text(
                l10n.packAuthorChanged(old.pack.author),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (pack.description case final value?) ...[
              const SizedBox(height: 8),
              Text(value.inLanguage(language)),
            ],
            const Divider(height: 28),
            Text(
              widget.origin == PackOrigin.local
                  ? l10n.packUnverified
                  : widget.release == null
                  ? l10n.packPreviouslyBundled
                  : l10n.packBundled,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            if (newAccess)
              Text(
                l10n.packNewAccess,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            Text(access),
            if (pack.bindings.contains(PackBinding.regions)) ...[
              const SizedBox(height: 10),
              Text(l10n.packRegionAccess),
            ],
            if (added.isNotEmpty || (info && shortcuts.isNotEmpty)) ...[
              const SizedBox(height: 10),
              Text(
                added.isNotEmpty ? l10n.packNewShortcuts : l10n.packActions,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(labels(added.isNotEmpty ? added : shortcuts)),
            ],
            if (shortcuts.contains(PackAction.nearby) ||
                shortcuts.contains(PackAction.map)) ...[
              const SizedBox(height: 10),
              Text(l10n.packLocationBoundary),
            ],
            if (pack.timeChanges.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(l10n.packTimedHint),
            ],
            if (widget.converted) ...[
              const SizedBox(height: 10),
              Text(l10n.packConversionNote),
            ],
            if (pack.search != null) ...[
              const SizedBox(height: 10),
              Text(l10n.packSearchHint),
            ],
            if (pack.station != null) ...[
              const SizedBox(height: 10),
              Text(l10n.packStationHint),
            ],
            if (pack.route != null) ...[
              const SizedBox(height: 10),
              Text(l10n.packRouteHint),
              Text(l10n.packRouteChanges),
              if (pack.route!.layers.isNotEmpty)
                Text(l10n.packLayerSummary(pack.route!.layers.length)),
            ],
            if (pack.arrival != null) ...[
              const SizedBox(height: 10),
              Text(l10n.packArrivalHint),
            ],
            if (newActions.isNotEmpty ||
                ((old == null || info) && rowActions.isNotEmpty)) ...[
              const SizedBox(height: 10),
              Text(
                newActions.isNotEmpty
                    ? l10n.packNewShortcuts
                    : l10n.packRouteTools,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                (newActions.isNotEmpty ? newActions : rowActions)
                    .map(
                      (action) =>
                          action.label(l10n, arrival: pack.route == null),
                    )
                    .join(' · '),
              ),
            ],
            if (pack.transit?.mobile == PackMobileNavigation.express) ...[
              const SizedBox(height: 10),
              Text(l10n.packExpressHint),
            ],
            if (pack.transit?.rail == PackRailSide.end) ...[
              const SizedBox(height: 10),
              Text(l10n.packEndRail),
            ],
            const SizedBox(height: 10),
            Text(l10n.packPrivacy),
            if (widget.rollback != null) ...[
              const SizedBox(height: 10),
              Text(l10n.packRollbackHint(pack.version)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(info ? l10n.commonClose : l10n.commonCancel),
          ),
          if (!info && canInstallOnly)
            TextButton(
              key: const ValueKey('pack-install-only'),
              onPressed: () => Navigator.pop(context, _Choice.install),
              child: Text(l10n.packInstall),
            ),
          if (!info)
            FilledButton(
              key: const ValueKey('pack-confirm'),
              onPressed: () => Navigator.pop(context, _Choice.use),
              child: Text(
                _update && !replacing ? l10n.packInstallUse : _primary(l10n),
              ),
            ),
        ],
      ),
    );
  }

  void _finish({required bool home}) {
    Navigator.of(context).popUntil(
      (route) =>
          route.isFirst || (!home && route.settings.name == AppRoutes.uiPacks),
    );
  }

  Future<void> _apply() async {
    if (_busy || _healthy != true) return;
    if (_conflict) {
      _edit(context, from: pack);
      return;
    }
    setState(() => _busy = true);
    try {
      if (_active) {
        await _library.useOriginal(ifCurrent: _library.selection);
        if (mounted) _finish(home: true);
        return;
      }
      final current = _installed;
      final choice = await _review();
      if (!mounted || choice == null) return;
      if (!identical(current, _installed)) throw PackLibraryError.stale;
      if (widget.rollback case final entry?) {
        final active = identical(_library.selection?.entry, entry);
        await _library.rollBack(entry);
        if (mounted) _finish(home: active);
        return;
      }
      final entry = _same
          ? current!
          : await _library.install(pack, widget.origin);
      if (choice == _Choice.use) await _library.activate(entry);
      if (!mounted) return;
      if (choice == _Choice.install) {
        packNotice(context, AppLocalizations.of(context).packSaved);
      }
      _finish(home: choice == _Choice.use);
    } catch (error) {
      if (mounted) packFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _tool(_Tool tool, BuildContext anchor) async {
    final l10n = AppLocalizations.of(context);
    final installed = _installed;
    try {
      switch (tool) {
        case _Tool.edit:
        case _Tool.remix:
          _edit(context, from: pack, update: tool == _Tool.edit);
        case _Tool.copy:
          await Clipboard.setData(ClipboardData(text: pack.source));
          if (mounted) packNotice(context, l10n.packCopied);
        case _Tool.link:
          final release = widget.release;
          if (release == null || widget.origin != PackOrigin.catalog) return;
          final link =
              'https://${AppRoutes.webHost}${AppRoutes.packPath(release)}';
          await Clipboard.setData(ClipboardData(text: link));
          if (mounted) packNotice(context, l10n.packLinkCopied);
        case _Tool.share:
          final box = anchor.findRenderObject() as RenderBox?;
          await PackFiles.export(
            pack,
            box == null ? null : box.localToGlobal(Offset.zero) & box.size,
          );
        case _Tool.rollback:
          if (installed == null) return;
          _preview(
            context,
            installed.previous(),
            widget.origin,
            rollback: installed,
          );
        case _Tool.remove:
          if (installed == null ||
              !await _confirmRemoval(context) ||
              !mounted) {
            return;
          }
          await _library.remove(installed);
          if (mounted) _finish(home: false);
        case _Tool.report:
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => FeedbackScreen(
                initialTitle: 'UI Pack: ${pack.id} v${pack.version}',
              ),
            ),
          );
      }
    } catch (error) {
      if (!mounted) return;
      if (tool == _Tool.share || tool == _Tool.copy || tool == _Tool.link) {
        packNotice(context, l10n.packShareError);
      } else {
        packFailure(context, error);
      }
    }
  }

  Widget _tools(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final items = {
      if (_same &&
          widget.origin == PackOrigin.local &&
          pack.version < UiPack.maxVersion)
        _Tool.edit: l10n.packEdit,
      _Tool.remix: l10n.packFork,
      if (widget.release != null) _Tool.link: l10n.packCopyLink,
      _Tool.copy: l10n.packCopy,
      _Tool.share: PackFiles.saveDialog ? l10n.packSaveFile : l10n.packShare,
      if (_same && _installed!.canRollBack) _Tool.rollback: l10n.packRollBack,
      if (_same) _Tool.remove: l10n.packRemove,
      _Tool.report: l10n.packReport,
    };
    return PopupMenuButton<_Tool>(
      key: const ValueKey('pack-tools'),
      enabled: !_busy,
      onSelected: (tool) => _tool(tool, context),
      itemBuilder: (_) => [
        for (final entry in items.entries)
          PopupMenuItem(value: entry.key, child: Text(entry.value)),
      ],
    );
  }

  /// Every possible time-dependent layout is reachable without changing the
  /// device clock. Boundary times are derived, never author-supplied labels.
  Widget _timeStrip(AppLocalizations l10n) {
    return SafeArea(
      top: false,
      bottom: false,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          spacing: 8,
          children: [
            Icon(Icons.schedule_rounded, semanticLabel: l10n.packTimed),
            for (final minute in <int?>[null, ...pack.timeChanges])
              ChoiceChip(
                key: ValueKey('pack-time-${minute ?? 'now'}'),
                selected: minute == _minute,
                label: Text(
                  minute == null ? l10n.packNow : PackTimeWindow.label(minute),
                ),
                onSelected: (_) => setState(() => _minute = minute),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    // A short landscape viewport cannot afford five rows of fixed chrome.
    // Keep the sample label trusted and combine controls with the app bar.
    final compact = size.height < 460 && size.width >= 480;
    final dark =
        (_brightness ?? Theme.of(context).brightness) == Brightness.dark;
    void showRoute() => _showSurface(
      PackRoutePreview(
        pack: pack,
        onFailure: () {
          if (mounted) {
            setState(() {
              _failedSurface = true;
              _healthy = false;
            });
          }
        },
      ),
    );
    // Host text: a document can never pass its sample off as live.
    final sampleLabel = Text(
      l10n.packSample,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(color: colors.onSurfaceVariant),
    );
    final surfaces = [
      if (pack.route != null)
        (
          const ValueKey('pack-preview-route'),
          Icons.route_outlined,
          l10n.packRoute,
          l10n.packPreviewRoute,
          showRoute,
        ),
      if (pack.search != null)
        (
          const ValueKey('pack-preview-search'),
          Icons.search_rounded,
          l10n.homeSearchTitle,
          l10n.packPreviewSearch,
          () => _sampleAction(PackAction.search),
        ),
      if (pack.station != null)
        (
          const ValueKey('pack-preview-station'),
          Icons.view_timeline_outlined,
          l10n.favoriteTypeStation,
          l10n.packPreviewStation,
          () => _showSurface(PackStationPreview(pack: pack)),
        ),
    ];
    final states = <Widget>[
      if (pack.usesFavorites)
        IconButton(
          tooltip: l10n.packSampleEmpty,
          icon: Icon(_empty ? Icons.favorite_border : Icons.favorite),
          onPressed: () => setState(() => _empty = !_empty),
        ),
      IconButton(
        key: const ValueKey('pack-preview-brightness'),
        tooltip: dark ? l10n.themeModeLight : l10n.themeModeDark,
        icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
        onPressed: () => setState(
          () => _brightness = dark ? Brightness.light : Brightness.dark,
        ),
      ),
    ];
    final primary = FilledButton(
      key: const ValueKey('pack-primary'),
      onPressed: _busy || _healthy != true ? null : _apply,
      child: Text(_primary(l10n)),
    );
    final problems = [
      if (_conflict) Text(l10n.packConflict),
      if (_healthy == false) Text(l10n.packLoadError),
    ];
    final description = pack.description?.inLanguage(
      Localizations.localeOf(context).languageCode,
    );
    // Everything about the sample sits together below it, apart from the
    // picture itself. Text can grow: only the button must always be visible.
    final panel = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
          child: Row(
            children: [
              Expanded(child: sampleLabel),
              ...states,
            ],
          ),
        ),
        if (description != null && size.height >= 700)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
        if (pack.timeChanges.isNotEmpty) _timeStrip(l10n),
        if (surfaces.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              spacing: 8,
              children: [
                for (final (key, icon, label, tooltip, open) in surfaces)
                  ActionChip(
                    key: key,
                    avatar: Icon(icon),
                    label: Text(label),
                    tooltip: tooltip,
                    onPressed: open,
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [...problems, primary],
          ),
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              pack.name.inLanguage(
                Localizations.localeOf(context).languageCode,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (compact) sampleLabel,
          ],
        ),
        actions: [
          if (compact)
            for (final (key, icon, _, tooltip, open) in surfaces)
              IconButton(
                key: key,
                icon: Icon(icon),
                tooltip: tooltip,
                onPressed: open,
              ),
          if (compact) ...states,
          IconButton(
            tooltip: l10n.packDetails,
            onPressed: () => _review(info: true),
            icon: const Icon(Icons.info_outline_rounded),
          ),
          Builder(builder: _tools),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Theme(
              data: dark == (Theme.of(context).brightness == Brightness.dark)
                  ? Theme.of(context)
                  : ThemeData(brightness: _brightness),
              child: TransitNavigation(
                pack: pack,
                selected: TransitMode.bus,
                onSelected: (mode) {
                  if (mode != TransitMode.bus) {
                    _sampleAction(PackAction.values.byName(mode.name));
                  }
                },
                child: PackSample(
                  pack: pack,
                  empty: _empty,
                  brightness: _brightness,
                  previewMinute: _minute,
                  open: _sampleAction,
                  onFrame: (healthy) {
                    if (!_failedSurface && healthy != _healthy) {
                      setState(() => _healthy = healthy);
                    }
                  },
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Material(
        color: colors.surfaceContainerLow,
        child: SafeArea(
          top: false,
          child: compact
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: pack.timeChanges.isEmpty
                            ? const SizedBox.shrink()
                            : _timeStrip(l10n),
                      ),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [...problems, primary],
                        ),
                      ),
                    ],
                  ),
                )
              : panel,
        ),
      ),
    );
  }
}
