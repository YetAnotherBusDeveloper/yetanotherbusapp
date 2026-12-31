import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_draft.dart';
import 'pack_messages.dart';
import 'route_layers.dart';
import 'route_sample.dart';
import 'transit_actions.dart';
import 'transit_draft.dart';
import 'transit_view.dart';

part 'transit_inspector.dart';

/// Edit an isolated, already validated snapshot. Done is one undoable change
/// in the parent editor; Back never mutates the parent or the installed pack.
class TransitEditor extends StatefulWidget {
  const TransitEditor({required this.initial, super.key});
  final UiPack initial;

  @override
  State<TransitEditor> createState() => _TransitEditorState();
}

class _TransitEditorState extends State<TransitEditor> {
  late UiPack _pack = widget.initial;
  final _history = PackDraftHistory();
  TransitScope _scope = TransitScope.stop;
  String? _component;
  SampleRide _ride = SampleRide.waiting;
  int? _sampleStop;
  bool _allStops = false;
  int _canvasWidth = 0;
  bool _inspect = true;
  bool _preview = true;
  Brightness? _brightness;
  bool _asking = false;

  TransitDraft get _draft => TransitDraft(_pack, _scope, component: _component);
  AppLocalizations get l10n => AppLocalizations.of(context);
  bool get _changed => _pack.source != widget.initial.source;
  List<PackLayer> get _layers => _scope == TransitScope.arrival
      ? const []
      : _pack.route?.layers ?? const [];
  Map<String, String> get _layerNames => {
    for (final layer in _layers)
      'layer.${layer.key}': layer.label.inLanguage(
        Localizations.localeOf(context).languageCode,
      ),
  };

  void _commit(void Function(TransitDraft) change) {
    final next = _draft;
    change(next);
    try {
      final pack = next.finish();
      if (pack.source == _pack.source) return;
      _history.beforeEdit(_pack.draft(), _scope.index);
      setState(() {
        _pack = pack;
        if (!next.names.contains(_component)) _component = null;
      });
    } on PackFormatException catch (error) {
      final hint = switch (error.issue) {
        PackIssue.limit => l10n.packComponentLimit,
        PackIssue.unreachable
            when error.path.endsWith('.bind') ||
                error.path.endsWith('.vehicles') ||
                error.path.endsWith('.eta') =>
          l10n.packCaseFailed,
        PackIssue.unreachable
            when error.path.endsWith('.expand') ||
                error.path.endsWith('.open') =>
          l10n.packExpandRequired,
        PackIssue.invalidValue ||
        PackIssue.duplicate ||
        PackIssue.unreachable => l10n.packProtectedFields,
        _ => null,
      };
      showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(l10n.packInvalidTemplate),
          content: Text([validationMessage(l10n, error), ?hint].join('\n\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.commonOkay),
            ),
          ],
        ),
      );
    }
  }

  void _restore(bool redo) {
    final next = _pack.draft();
    final scope = _history.restore(next, _scope.index, redo: redo);
    setState(() {
      _component = null;
      _scope = TransitScope.values[scope];
      _pack = UiPack.decode(jsonEncode(next));
    });
  }

  Future<bool> _confirm(String title, String confirm) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(confirm),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _back() async {
    if (_asking) return;
    if (_component != null) {
      setState(() => _component = null);
      return;
    }
    _asking = true;
    final leave =
        !_changed || await _confirm(l10n.packDiscard, l10n.packDiscardAction);
    _asking = false;
    if (mounted && leave) Navigator.of(context).pop();
  }

  Future<T?> _sheet<T>(Widget content) => showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(
      maxWidth: 600,
      maxHeight: MediaQuery.sizeOf(context).height * .86,
    ),
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: content,
      ),
    ),
  );

  Future<void> _inspectAt(List<int> path, {PieceJson? adding}) async {
    final draft = _draft;
    final original = adding ?? draft.at(path);
    final result = await _sheet<PieceJson>(
      _Inspector(
        original: original,
        scope: _scope,
        inserting: adding != null,
        component: _component,
        names: draft.linkable,
        hosts: draft.hosts,
        layers: draft.hosts.includesArrival ? const {} : _layerNames,
      ),
    );
    if (!mounted || result == null) return;
    _commit((draft) {
      if (adding != null) {
        draft.add(path, result);
      } else {
        draft.replace(path, result);
      }
    });
  }

  Future<void> _layout() async {
    final draft = _draft;
    final result = await _sheet<PieceJson>(
      _LayoutOptions(initial: draft.settings, scope: _scope),
    );
    if (!mounted || result == null) return;
    _commit((next) {
      if (_scope != TransitScope.header) {
        next.setTap(ItemTap.values.byName(result['tap'] ?? 'open'));
      }
      if (_scope != TransitScope.arrival) {
        for (final key in ['directions', 'map', 'gap', 'dock', 'layers']) {
          if (result.containsKey(key)) {
            next.settings[key] = result[key];
          } else {
            next.settings.remove(key);
          }
        }
      }
    });
  }

  Future<void> _add(List<int> path) async {
    final draft = _draft;
    final template = draft.template!;
    final hosts = draft.hosts;
    final linkable = draft.linkable;
    final suggested = const [
      TransitAction.favorite,
      TransitAction.map,
      TransitAction.open,
    ].where(hosts.acceptsAction).firstOrNull;
    final disclosure = const [
      TransitAction.schedule,
      TransitAction.info,
      TransitAction.open,
    ].where(hosts.acceptsAction).firstOrNull;
    final result = await _sheet<String>(
      _ToolList(
        title: l10n.packAddPiece,
        choices: {
          for (final kind in PieceKind.values)
            if (hosts.acceptsKind(kind) &&
                kind != PieceKind.eta &&
                kind != PieceKind.choose &&
                (kind != PieceKind.use || linkable.isNotEmpty) &&
                (kind != PieceKind.button || suggested != null) &&
                (kind != PieceKind.vehicles || !template.hasVehiclesSlot) &&
                (kind != PieceKind.fleet || !template.hasFleet) &&
                (kind != PieceKind.field || !hosts.includesArrival))
              kind.name: (_kindIcon(kind), _kindName(l10n, kind)),
          if (!template.expandable && disclosure != null)
            'disclosure': (Icons.unfold_more_rounded, l10n.packAddExpansion),
        },
      ),
    );
    if (!mounted || result == null) return;
    if (result == 'disclosure') {
      _commit(
        (d) => d.add(
          path,
          TransitDraft.group(PieceKind.column, [
            {...TransitDraft.button(TransitAction.expand), 'look': 'label'},
            {
              ...TransitDraft.button(disclosure!),
              'look': 'filled',
              'when': 'expanded',
            },
          ]),
        ),
      );
      return;
    }
    final kind = PieceKind.values.byName(result);
    final PieceJson next = switch (kind) {
      PieceKind.row || PieceKind.column || PieceKind.wrap => TransitDraft.group(
        kind,
        [
          {'type': 'rule'},
        ],
      ),
      PieceKind.field => TransitDraft.field(
        hosts.acceptsField(TransitField.number)
            ? TransitField.number
            : TransitField.route,
      ),
      PieceKind.icon => {'type': 'icon', 'name': 'bus'},
      PieceKind.button => TransitDraft.button(suggested!),
      PieceKind.use => TransitDraft.use(linkable.first),
      _ => {'type': kind.name},
    };
    await _inspectAt(path, adding: next);
  }

  Future<void> _extract(List<int> path) async {
    final draft = _draft;
    final id = await _sheet<String>(
      _NamePart(initial: draft.nextId, used: draft.names),
    );
    if (mounted && id != null) _commit((d) => d.extract(path, id));
  }

  Future<void> _move(List<int> source) async {
    final draft = _draft;
    final places = [
      for (final path in draft.paths)
        if (draft.at(path)['children'] != null &&
            draft.at(path)['type'] != 'choose' &&
            TransitDraft.canMove(source, path))
          path,
    ];
    if (places.isEmpty) {
      packNotice(context, l10n.packNoContainer);
      return;
    }
    final destination = await _sheet<String>(
      _ToolList(
        title: l10n.packMovePiece,
        choices: {
          for (final (i, path) in places.indexed)
            '$i': (
              Icons.subdirectory_arrow_right_rounded,
              '${_number(path)}  ${_description(l10n, draft.at(path), _scope, _layerNames)}',
            ),
        },
      ),
    );
    if (mounted && destination != null) {
      _commit((d) => d.move(source, places[int.parse(destination)]));
    }
  }

  Future<void> _more(List<int> path) async {
    final draft = _draft;
    final node = draft.at(path);
    final choice = node['type'] == 'choose';
    final group = node['children'] is List && !choice;
    final link = node['type'] == 'use';
    final parent = path.isEmpty
        ? null
        : draft.at(path.sublist(0, path.length - 1));
    final brothers = parent?['children'] as List?;
    final removable = brothers != null && parent?['type'] != 'choose';
    final result = await _sheet<String>(
      _ToolList(
        title: _description(l10n, node, _scope, _layerNames),
        choices: {
          if (group) 'add': (Icons.add_rounded, l10n.packAddPiece),
          if (choice) ...{
            'yes': (Icons.call_made_rounded, l10n.packKeepYes),
            'no': (Icons.call_received_rounded, l10n.packKeepNo),
          } else
            'branch': (Icons.call_split_rounded, l10n.packChoose),
          if (link) ...{
            'shared': (Icons.hub_outlined, l10n.packModifyAll),
            'detach': (Icons.link_off_rounded, l10n.packDetach),
          },
          if (brothers != null) ...{
            if (path.last > 0) 'up': (Icons.arrow_upward_rounded, l10n.packUp),
            if (path.last < brothers.length - 1)
              'down': (Icons.arrow_downward_rounded, l10n.packDown),
          },
          if (removable) ...{
            'move': (
              Icons.subdirectory_arrow_right_rounded,
              l10n.packMovePiece,
            ),
            'duplicate': (Icons.copy_rounded, l10n.packClonePiece),
          },
          'wrap': (Icons.dashboard_customize_outlined, l10n.packNestPiece),
          if (!link && draft.names.length < TransitTemplate.maxComponents)
            'extract': (Icons.add_link_rounded, l10n.packExtract),
          if (!link && draft.linkable.isNotEmpty)
            'reuse': (Icons.link_rounded, l10n.packReplaceComponent),
          if (removable)
            'delete': (Icons.delete_outline_rounded, l10n.commonDelete),
        },
      ),
    );
    if (!mounted || result == null) return;
    switch (result) {
      case 'add':
        await _add(path);
      case 'yes':
      case 'no':
        _commit((d) => d.keepBranch(path, result == 'yes' ? 0 : 1));
      case 'branch':
        final test = await _sheet<String>(
          _ToolList(
            title: l10n.packChoose,
            choices: {
              if (!draft.hosts.includesArrival &&
                  _layers.length < TransitTemplate.maxLayers)
                'new-layer': (Icons.layers_outlined, l10n.packNewLayer),
              if (!draft.hosts.includesArrival)
                for (final label in _layerNames.entries)
                  label.key: (
                    Icons.layers_outlined,
                    l10n.packLayerChoice(label.value),
                  ),
              for (final test in TransitTest.values.where(
                draft.hosts.acceptsTest,
              ))
                if (test != TransitTest.expanded || draft.template!.expandable)
                  test.name: (Icons.call_split_rounded, _testName(l10n, test)),
            },
          ),
        );
        if (!mounted || test == null) return;
        if (test == 'new-layer') {
          final label = await _sheet<String>(
            _NamePart(
              initial: '',
              used: _layerNames.values.toList(),
              layer: true,
            ),
          );
          if (mounted && label != null) {
            _commit((d) => d.branchWithLayer(path, label));
          }
        } else {
          _commit((d) => d.branch(path, test));
        }
      case 'shared':
        setState(() => _component = node['id'] as String);
      case 'detach':
        _commit((d) => d.detach(path));
      case 'up':
        _commit((d) => d.swap(path, -1));
      case 'down':
        _commit((d) => d.swap(path, 1));
      case 'move':
        await _move(path);
      case 'duplicate':
        _commit((d) => d.duplicate(path));
      case 'extract':
        await _extract(path);
      case 'reuse':
        final ref = await _sheet<String>(
          _ToolList(
            title: l10n.packReplaceComponent,
            choices: {
              for (final name in draft.linkable)
                name: (Icons.link_rounded, name),
            },
          ),
        );
        if (mounted && ref != null) _commit((d) => d.link(path, ref));
      case 'delete':
        _commit((d) => d.remove(path));
      case 'wrap':
        final type = await _sheet<String>(
          _ToolList(
            title: l10n.packNestPiece,
            choices: {
              for (final kind in PieceKind.values.where(
                (kind) => kind.container,
              ))
                kind.name: (_kindIcon(kind), _kindName(l10n, kind)),
            },
          ),
        );
        if (mounted && type != null) {
          _commit((d) => d.wrap(path, PieceKind.values.byName(type)));
        }
    }
  }

  void _pick(TransitPiece piece) {
    final address = _draft.addressOf(piece);
    if (address == null) return;
    setState(() => _component = address.component);
    _inspectAt(address.trail);
  }

  void _fullScreen() {
    final brightness = _brightness ?? Theme.of(context).brightness;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Theme(
          data: ThemeData(brightness: brightness),
          child: PackRoutePreview(pack: _pack, initial: _ride),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final enabled = draft.root != null;
    return PopScope<PieceJson>(
      canPop: !_changed && _component == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(
            l10n.packWorkbench,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              key: const ValueKey('tree-undo'),
              tooltip: l10n.commonUndo,
              onPressed: _history.canUndo ? () => _restore(false) : null,
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              key: const ValueKey('tree-redo'),
              tooltip: l10n.packRedo,
              onPressed: _history.canRedo ? () => _restore(true) : null,
              icon: const Icon(Icons.redo_rounded),
            ),
            IconButton(
              key: const ValueKey('tree-done'),
              tooltip: l10n.commonDone,
              onPressed: () => Navigator.pop(context, _pack.draft()),
              icon: const Icon(Icons.check_rounded),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final scope in [
                      TransitScope.stop,
                      TransitScope.header,
                      TransitScope.arrival,
                    ])
                      ChoiceChip(
                        key: ValueKey('tree-scope-${scope.name}'),
                        label: Text(_scopeName(l10n, scope)),
                        selected: scope == _scope,
                        onSelected: (_) => setState(() {
                          _component = null;
                          _scope = scope;
                        }),
                      ),
                    if (enabled)
                      IconButton(
                        tooltip: l10n.packLive,
                        onPressed: () => setState(() => _preview = !_preview),
                        icon: Icon(
                          _preview
                              ? Icons.visibility_rounded
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: !enabled
                    ? _start()
                    : LayoutBuilder(
                        builder: (context, size) {
                          final wide = size.maxWidth >= 800;
                          final visible =
                              _preview && (wide || size.maxHeight >= 340);
                          return Flex(
                            direction: wide ? Axis.horizontal : Axis.vertical,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (visible)
                                SizedBox(
                                  width: wide
                                      ? (size.maxWidth * .45).clamp(
                                          340.0,
                                          680.0,
                                        )
                                      : null,
                                  height: wide
                                      ? null
                                      : (size.maxHeight * .35).clamp(
                                          142.0,
                                          295.0,
                                        ),
                                  child: RouteLayers(
                                    layers: _layers,
                                    child: _stage(draft),
                                  ),
                                ),
                              Expanded(child: _tree(draft)),
                            ],
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _start() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(26),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              switch (_scope) {
                TransitScope.stop => Icons.view_agenda_outlined,
                TransitScope.header => Icons.vertical_split_outlined,
                TransitScope.arrival => Icons.departure_board_outlined,
              },
              size: 44,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 14),
            Text(
              _scopeName(l10n, _scope),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            Text(switch (_scope) {
              TransitScope.stop => l10n.packEnableItem,
              TransitScope.header => l10n.packEnableHeader,
              TransitScope.arrival =>
                !_pack.hasDepartures && _pack.station == null
                    ? l10n.packEnableStation
                    : l10n.packArrivalHint,
            }, textAlign: TextAlign.center),
            const SizedBox(height: 22),
            FilledButton.icon(
              key: const ValueKey('tree-start'),
              onPressed: () => _commit((draft) => draft.enable()),
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.packStartTree),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _chooseSampleStop() async {
    final all = _allStops && _scope == TransitScope.stop;
    final selected = await _sheet<String>(
      _ToolList(
        title: l10n.packSampleChooseStop,
        choices: {
          'auto': (
            _sampleStop == null && !all
                ? Icons.check_rounded
                : Icons.auto_awesome_outlined,
            l10n.packAuto,
          ),
          if (_scope == TransitScope.stop)
            'all': (
              all ? Icons.check_rounded : Icons.view_list_rounded,
              l10n.packSampleAllStops,
            ),
          for (final (i, name) in TransitSample.stops(l10n).indexed)
            '$i': (
              _sampleStop == i ? Icons.check_rounded : Icons.pin_drop_outlined,
              '${(i + 1).toString().padLeft(2, '0')} · $name',
            ),
        },
      ),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _sampleStop = int.tryParse(selected);
      _allStops = selected == 'all';
    });
  }

  Widget _stage(TransitDraft draft) {
    final theme = Theme.of(context);
    final brightness = _brightness ?? theme.brightness;
    final dark = brightness == Brightness.dark;
    // Keep the same sample alive when switching from interaction to pick
    // mode, so an author can select the inside of an unfolded card.
    Widget sample = TransitInspector(
      pick: _inspect ? _pick : null,
      highlights: _inspect ? draft.hosts.roots : const {},
      child: TransitSample(
        key: ValueKey(_scope),
        pack: _pack,
        scope: _scope,
        ride: _ride,
        stopIndex: _sampleStop,
        allStops: _allStops,
      ),
    );
    if (_canvasWidth != 0) {
      sample = Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(width: _canvasWidth + 20.0, child: sample),
        ),
      );
    }
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerLow,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _canvasWidth == 0
                      ? (_inspect ? l10n.packTapSample : l10n.packSample)
                      : '$_canvasWidth dp',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium,
                ),
              ),
              IconButton(
                key: const ValueKey('tree-test'),
                tooltip: _inspect
                    ? l10n.packTryInteractions
                    : l10n.packPickInPreview,
                onPressed: () => setState(() => _inspect = !_inspect),
                icon: Icon(
                  _inspect
                      ? Icons.play_arrow_rounded
                      : Icons.touch_app_outlined,
                ),
              ),
              PopupMenuButton<Object>(
                key: const ValueKey('tree-state'),
                tooltip: l10n.packSampleStatus,
                icon: const Icon(Icons.tune_rounded),
                onSelected: (value) {
                  if (value == 'stop') {
                    _chooseSampleStop();
                  } else {
                    setState(() {
                      if (value is SampleRide) _ride = value;
                      if (value is int) _canvasWidth = value;
                    });
                  }
                },
                itemBuilder: (_) => [
                  if (_scope != TransitScope.header) ...[
                    PopupMenuItem(
                      key: const ValueKey('tree-stop-picker'),
                      value: 'stop',
                      child: Text(l10n.packSampleChooseStop),
                    ),
                    const PopupMenuDivider(),
                  ],
                  for (final mode in SampleRide.values)
                    CheckedPopupMenuItem(
                      key: ValueKey('tree-case-${mode.name}'),
                      value: mode,
                      checked: _ride == mode,
                      child: Text(mode.label(l10n)),
                    ),
                  const PopupMenuDivider(),
                  for (final (width, label) in [
                    (0, l10n.packAuto),
                    (320, '${l10n.packNarrow} · 320 dp'),
                    (680, '${l10n.packWide} · 680 dp'),
                  ])
                    CheckedPopupMenuItem(
                      key: ValueKey('tree-width-$width'),
                      value: width,
                      checked: _canvasWidth == width,
                      child: Text(label),
                    ),
                ],
              ),
              if (_layers.isNotEmpty) const RouteLayerMenu(),
              IconButton(
                tooltip: dark ? l10n.themeModeLight : l10n.themeModeDark,
                icon: Icon(
                  dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                ),
                onPressed: () => setState(
                  () => _brightness = dark ? Brightness.light : Brightness.dark,
                ),
              ),
              if (_pack.route != null && _scope != TransitScope.arrival)
                IconButton(
                  key: const ValueKey('tree-full'),
                  tooltip: l10n.packPreviewRoute,
                  onPressed: _fullScreen,
                  icon: const Icon(Icons.open_in_full_rounded),
                ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Theme(
                data: brightness == theme.brightness
                    ? theme
                    : ThemeData(brightness: brightness),
                child: sample,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tree(TransitDraft draft) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final count = draft.template!.nodeCount;
    return ListView(
      key: ValueKey(('tree', _scope, _component)),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 30),
      children: [
        if (_component != null) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('tree-root'),
              onPressed: () => setState(() => _component = null),
              icon: const Icon(Icons.arrow_back_rounded),
              label: Text(l10n.packTreeRoot),
            ),
          ),
          Text(
            l10n.packEditEveryUse(_component!),
            style: theme.textTheme.titleMedium,
          ),
          Text(l10n.packUsesHint, style: theme.textTheme.bodySmall),
          Wrap(
            spacing: 8,
            children: [
              for (final usage in draft.hosts.counts.entries)
                ChoiceChip(
                  key: ValueKey('tree-use-${usage.key.name}'),
                  selected: _scope == usage.key,
                  onSelected: (_) => setState(() {
                    _scope = usage.key;
                    _preview = true;
                  }),
                  label: Text(
                    '${_scopeName(l10n, usage.key)} × ${usage.value}',
                  ),
                ),
            ],
          ),
        ] else ...[
          ListTile(
            key: const ValueKey('tree-layout'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.tune_rounded),
            title: Text(l10n.packRouteOptions),
            subtitle: Text(
              _scope == TransitScope.header
                  ? l10n.packDirectionsPlacement
                  : draft.template!.tap == ItemTap.expand
                  ? l10n.packTapExpand
                  : l10n.packTapOpen,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _layout,
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.packTreeTitle,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Text(
                '$count / ${TransitTemplate.maxNodes}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(l10n.packTreeHint, style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 8),
        for (final path in draft.paths) _line(draft, path),
        if (_component == null) ...[
          const Divider(height: 26),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('tree-disable'),
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(l10n.packDisableTree),
              onPressed: () async {
                if (await _confirm(
                      _scope == TransitScope.stop
                          ? l10n.packDisableRoute
                          : l10n.packDisableTree,
                      l10n.commonDelete,
                    ) &&
                    mounted) {
                  _commit((d) => d.disable());
                }
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _line(TransitDraft draft, List<int> path) {
    final node = draft.at(path);
    final kind = PieceKind.values.byName(node['type']);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final code = path.isEmpty ? 'root' : path.join('-');
    final condition = node['when'] as String?;
    final branch =
        path.isNotEmpty &&
        draft.at(path.sublist(0, path.length - 1))['type'] == 'choose';
    final label = [
      if (branch) path.last == 0 ? l10n.packChooseYes : l10n.packChooseNo,
      _description(l10n, node, _scope, _layerNames),
    ].join(' · ');
    return Padding(
      padding: EdgeInsetsDirectional.only(start: path.length * 14),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('piece-$code'),
          onTap: () => _inspectAt(path),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 10),
            child: Row(
              children: [
                Icon(
                  _kindIcon(kind),
                  size: 20,
                  color: kind.container
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: kind.container ? FontWeight.w700 : null,
                          ),
                        ),
                        if (condition != null)
                          Text(
                            _conditionName(l10n, condition, _layerNames),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (kind.container)
                  IconButton(
                    key: ValueKey('piece-add-$code'),
                    tooltip: l10n.packAddPiece,
                    onPressed:
                        (node['children'] as List).length <
                            TransitTemplate.maxChildren
                        ? () => _add(path)
                        : null,
                    icon: const Icon(Icons.add_rounded),
                  ),
                IconButton(
                  key: ValueKey('piece-more-$code'),
                  tooltip: l10n.packEditComponent,
                  onPressed: () => _more(path),
                  icon: const Icon(Icons.more_vert_rounded),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _number(List<int> path) =>
    path.isEmpty ? '◉' : path.map((i) => i + 1).join('.');

class _ToolList extends StatelessWidget {
  const _ToolList({required this.title, required this.choices});
  final String title;
  final Map<String, (IconData, String)> choices;
  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: Text(title, style: Theme.of(context).textTheme.titleLarge),
      ),
      for (final entry in choices.entries)
        ListTile(
          key: ValueKey('piece-tool-${entry.key}'),
          leading: Icon(entry.value.$1),
          title: Text(entry.value.$2),
          onTap: () => Navigator.pop(context, entry.key),
        ),
    ],
  );
}
