part of 'transit_editor.dart';

String _scopeName(AppLocalizations l, TransitScope scope) => switch (scope) {
  TransitScope.header => l.packRouteHeader,
  TransitScope.stop => l.packRouteItem,
  TransitScope.arrival => l.packArrival,
};

String _kindName(AppLocalizations l, PieceKind kind) => switch (kind) {
  PieceKind.row => l.packRow,
  PieceKind.column => l.packColumn,
  PieceKind.wrap => l.packWrap,
  PieceKind.field => l.packDataField,
  PieceKind.eta => l.routeMapArrival,
  PieceKind.vehicles => l.packStopVehicles,
  PieceKind.fleet => l.packFleet,
  PieceKind.icon => l.packSymbol,
  PieceKind.rule => l.packDivider,
  PieceKind.button => l.packButton,
  PieceKind.choose => l.packChoose,
  PieceKind.use => l.packReuse,
};

IconData _kindIcon(PieceKind kind) => switch (kind) {
  PieceKind.row => Icons.view_column_outlined,
  PieceKind.column => Icons.view_agenda_outlined,
  PieceKind.wrap => Icons.wrap_text_rounded,
  PieceKind.field => Icons.text_fields_rounded,
  PieceKind.eta => Icons.departure_board_rounded,
  PieceKind.vehicles => Icons.directions_bus_rounded,
  PieceKind.fleet => Icons.route_rounded,
  PieceKind.icon => Icons.emoji_symbols_rounded,
  PieceKind.rule => Icons.horizontal_rule_rounded,
  PieceKind.button => Icons.touch_app_outlined,
  PieceKind.choose => Icons.call_split_rounded,
  PieceKind.use => Icons.link_rounded,
};

String _fieldName(AppLocalizations l, TransitField field) => switch (field) {
  TransitField.route => l.packFieldRoute,
  TransitField.direction => l.packDirection,
  TransitField.stop => l.packStopLabel,
  TransitField.number => l.packOrdinal,
  TransitField.stops => l.packStopsTotal,
};
String _testName(AppLocalizations l, TransitTest test) => switch (test) {
  TransitTest.dark => l.packConditionDark,
  TransitTest.wide => l.packWide,
  TransitTest.expanded => l.packConditionExpanded,
  TransitTest.loading => l.packSampleLoading,
  TransitTest.hasVehicles => l.packConditionVehicle,
  TransitTest.hasDestination => l.packSampleRiding,
  TransitTest.tripEnabled => l.packConditionTrip,
  TransitTest.paused => l.packSamplePaused,
  TransitTest.first => l.packConditionFirst,
  TransitTest.last => l.packConditionLast,
  TransitTest.odd => l.packConditionOdd,
  TransitTest.boarding => l.packConditionBoarding,
  TransitTest.destination => l.packConditionDestination,
  TransitTest.hasAlert => l.packConditionAlert,
};

String _conditionName(
  AppLocalizations l,
  String condition,
  Map<String, String> layers,
) {
  final invert = condition.startsWith('!');
  final name = invert ? condition.substring(1) : condition;
  final label = name.startsWith('layer.')
      ? l.packLayerChoice(layers[name] ?? name.substring(6))
      : _testName(l, TransitTest.values.byName(name));
  return '${invert ? l.packInverse : l.packVisibility} · $label';
}

String _description(
  AppLocalizations l,
  PieceJson node,
  TransitScope scope,
  Map<String, String> layers,
) {
  final kind = PieceKind.values.byName(node['type']);
  final name = _kindName(l, kind);
  return switch (kind) {
    PieceKind.field => _fieldName(l, TransitField.values.byName(node['bind'])),
    PieceKind.button =>
      TransitAction.values
          .byName(node['action'])
          .label(l, arrival: scope == TransitScope.arrival),
    PieceKind.use => '$name · ${node['id']}',
    PieceKind.choose => '$name · ${_conditionName(l, node['test'], layers)}',
    PieceKind.eta => '$name · ${node['size'] ?? 58}',
    _ when kind.container => '$name · ${(node['children'] as List).length}',
    _ => name,
  };
}

/// One scrollable inspector with a persistent commit button. All sheet changes
/// are tentative until the complete document passes validation.
class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.title,
    required this.commit,
    required this.controls,
  });
  final String title;
  final VoidCallback? commit;
  final List<Widget> controls;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 8, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              onPressed: () => Navigator.pop(context),
              tooltip: AppLocalizations.of(context).commonClose,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
      Flexible(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: controls,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const ValueKey('piece-apply'),
            onPressed: commit,
            child: Text(
              AppLocalizations.of(context).packKeepTree,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    ],
  );
}

class _NamePart extends StatefulWidget {
  const _NamePart({
    required this.initial,
    required this.used,
    this.layer = false,
  });
  final String initial;
  final List<String> used;
  final bool layer;
  @override
  State<_NamePart> createState() => _NamePartState();
}

class _NamePartState extends State<_NamePart> {
  late String value = widget.initial;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final valid =
        (widget.layer
            ? value.trim().isNotEmpty
            : RegExp(r'^[a-z][a-z0-9-]{0,23}$').hasMatch(value)) &&
        !widget.used.contains(value);
    return _Sheet(
      title: widget.layer ? l.packNewLayer : l.packExtract,
      commit: valid ? () => Navigator.pop(context, value) : null,
      controls: [
        TextFormField(
          key: const ValueKey('piece-id'),
          initialValue: value,
          maxLength: 24,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: widget.layer ? l.packLayerTitle : l.packComponentId,
            errorText: valid || value.isEmpty
                ? null
                : widget.used.contains(value)
                ? l.packDuplicate
                : l.packInvalid,
          ),
          onChanged: (next) => setState(() => value = next),
        ),
        Text(widget.layer ? l.packLayerHint : l.packIdentifierHint),
      ],
    );
  }
}

Widget _label(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.only(top: 14, bottom: 6),
  child: Text(text, style: Theme.of(context).textTheme.labelLarge),
);

Widget _choices(
  BuildContext context,
  String title,
  String property,
  Map<String, String> choices,
  String value,
  ValueChanged<String> select, {
  Map<String, IconData>? icons,
}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    _label(context, title),
    Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final entry in choices.entries)
          ChoiceChip(
            key: ValueKey('piece-$property-${entry.key}'),
            selected: value == entry.key,
            avatar: icons?[entry.key] == null
                ? null
                : Icon(icons![entry.key], size: 18),
            onSelected: (_) => select(entry.key),
            label: Text(entry.value),
          ),
      ],
    ),
  ],
);

Widget _slider(
  BuildContext context,
  String title,
  String key,
  int value,
  int min,
  int max,
  ValueChanged<int> change, {
  int step = 1,
  VoidCallback? reset,
}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Row(
      children: [
        Expanded(child: _label(context, '$title · $value')),
        if (reset != null)
          TextButton(
            onPressed: reset,
            child: Text(AppLocalizations.of(context).packAuto),
          ),
      ],
    ),
    Slider(
      key: ValueKey('piece-slider-$key'),
      value: value.toDouble(),
      min: min.toDouble(),
      max: max.toDouble(),
      divisions: (max - min) ~/ step,
      label: '$value',
      onChanged: (v) => change(v.round()),
    ),
  ],
);

class _LayoutOptions extends StatefulWidget {
  const _LayoutOptions({required this.initial, required this.scope});
  final PieceJson initial;
  final TransitScope scope;
  @override
  State<_LayoutOptions> createState() => _LayoutOptionsState();
}

class _LayoutOptionsState extends State<_LayoutOptions> {
  late final draft = TransitDraft.clone(widget.initial);
  Widget _layer(BuildContext context, PieceJson layer) {
    final lang = Localizations.localeOf(context).languageCode == 'zh'
        ? 'zh'
        : 'en';
    final label = layer['label'];
    final l = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: TextFormField(
            key: ValueKey('layer-label-${layer['key']}'),
            maxLength: 24,
            initialValue: label is String ? label : label[lang],
            decoration: InputDecoration(labelText: l.packLayerTitle),
            onChanged: (value) {
              if (label is String) {
                layer['label'] = value;
              } else {
                label[lang] = value;
              }
            },
          ),
        ),
        Tooltip(
          message: l.packLayerInitial,
          child: Switch(
            key: ValueKey('layer-initial-${layer['key']}'),
            value: layer['initial'] == true,
            onChanged: (value) => setState(() => layer['initial'] = value),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tools = List<String>.from(draft['dock'] ?? const []);
    return _Sheet(
      title: l.packRouteOptions,
      commit: () => Navigator.pop(context, draft),
      controls: [
        if (widget.scope != TransitScope.header) ...[
          _choices(
            context,
            l.packTapAction,
            'tap',
            {'open': l.packTapOpen, 'expand': l.packTapExpand},
            draft['tap'] ?? 'open',
            (v) => setState(() => draft['tap'] = v),
          ),
          const SizedBox(height: 6),
          Text(l.packTapExplain, style: Theme.of(context).textTheme.bodySmall),
        ],
        if (widget.scope != TransitScope.arrival) ...[
          if (draft['layers'] case final List layers) ...[
            _label(context, l.packLayers),
            Text(
              l.packLayerRemove,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final layer in layers) _layer(context, layer as PieceJson),
          ],
          _choices(
            context,
            l.packDirectionsPlacement,
            'directions',
            {
              'top': l.packAbove,
              'bottom': l.packBelow,
              'picker': l.packSelector,
            },
            draft['directions'] ?? 'top',
            (v) => setState(() => draft['directions'] = v),
          ),
          _choices(
            context,
            l.packMapPlacement,
            'map',
            {'start': l.packLeft, 'end': l.packRight},
            draft['map'] ?? 'end',
            (v) => setState(() => draft['map'] = v),
          ),
          _label(context, l.packRouteTools),
          Text(l.packSelectTool, style: Theme.of(context).textTheme.bodySmall),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final action in TransitAction.routeTools)
                FilterChip(
                  key: ValueKey('piece-dock-${action.name}'),
                  label: Text(
                    [
                      if (tools.contains(action.name))
                        '${tools.indexOf(action.name) + 1}.',
                      action.label(l),
                    ].join(' '),
                  ),
                  selected: tools.contains(action.name),
                  onSelected:
                      !tools.contains(action.name) &&
                          tools.length >= TransitTemplate.maxDock
                      ? null
                      : (value) => setState(() {
                          if (value) {
                            tools.add(action.name);
                          } else {
                            tools.remove(action.name);
                          }
                          if (tools.isEmpty) {
                            draft.remove('dock');
                          } else {
                            draft['dock'] = tools;
                          }
                        }),
                ),
            ],
          ),
          _slider(
            context,
            l.packSpacing,
            'gap',
            draft['gap'] ?? 8,
            0,
            20,
            (v) => setState(() => draft['gap'] = v),
          ),
        ],
      ],
    );
  }
}

class _Inspector extends StatefulWidget {
  const _Inspector({
    required this.original,
    required this.scope,
    required this.inserting,
    required this.component,
    required this.names,
    required this.hosts,
    required this.layers,
  });
  final PieceJson original;
  final TransitScope scope;
  final bool inserting;
  final String? component;
  final List<String> names;
  final PieceHosts hosts;
  final Map<String, String> layers;
  @override
  State<_Inspector> createState() => _InspectorState();
}

class _InspectorState extends State<_Inspector> {
  late final draft = TransitDraft.clone(widget.original);
  void _write(String key, Object? value) => setState(() {
    if (value == null) {
      draft.remove(key);
    } else {
      draft[key] = value;
    }
    if (key == 'type' && value != 'row') draft.remove('fold');
  });
  Widget options(
    String key,
    String label,
    Map<String, String> choices, {
    Map<String, IconData>? icons,
  }) => _choices(
    context,
    label,
    key,
    choices,
    draft[key] ?? choices.keys.first,
    (v) => _write(key, v),
    icons: icons,
  );
  Widget slider(
    String key,
    String title,
    int fallback,
    int min,
    int max, {
    int step = 1,
    bool reset = false,
  }) => _slider(
    context,
    title,
    key,
    draft[key] ?? fallback,
    min,
    max,
    (v) => _write(key, v),
    step: step,
    reset: reset ? () => _write(key, null) : null,
  );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scope = widget.scope;
    final hosts = widget.hosts;
    final kind = PieceKind.values.byName(draft['type']);
    final when = draft['when'] as String?;
    final inverted = when?.startsWith('!') ?? false;
    final required =
        kind == PieceKind.eta ||
        kind == PieceKind.vehicles ||
        (kind == PieceKind.field &&
            (draft['bind'] == 'stop' || hosts.includesArrival));
    return _Sheet(
      title: widget.inserting
          ? l.packAddPiece
          : _description(l, draft, scope, widget.layers),
      commit: () => Navigator.pop(context, draft),
      controls: [
        if (widget.component != null) ...[
          Text(
            l.packEditEveryUse(widget.component!),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          Text(
            [
              for (final usage in hosts.counts.entries)
                '${_scopeName(l, usage.key)} × ${usage.value}',
            ].join(' · '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (kind == PieceKind.choose) ...[
          Text(l.packChooseHint),
          _choices(
            context,
            l.packChoose,
            'test',
            {
              for (final layer in widget.layers.entries)
                layer.key: l.packLayerChoice(layer.value),
              for (final test in TransitTest.values.where(hosts.acceptsTest))
                test.name: _testName(l, test),
            },
            (draft['test'] as String).replaceFirst('!', ''),
            (v) => _write(
              'test',
              (draft['test'] as String).startsWith('!') ? '!$v' : v,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.packInverse),
            value: (draft['test'] as String).startsWith('!'),
            onChanged: (value) => _write(
              'test',
              value
                  ? '!${draft['test']}'
                  : (draft['test'] as String).substring(1),
            ),
          ),
        ],
        if (kind.container) ...[
          options('type', l.packAppearance, {
            for (final type in PieceKind.values.where((k) => k.container))
              type.name: _kindName(l, type),
          }),
          options('tone', l.packSurface, {
            'plain': l.packBare,
            'card': l.packCards,
            'tint': l.packSoft,
            'ink': l.packInk,
            'outline': l.packOutline,
          }),
          options('align', l.packAlign, {
            'start': l.packStart,
            'center': l.packCenter,
            'end': l.packEnd,
          }),
          slider('gap', l.packSpacing, 6, 0, 20),
          slider('inset', l.packInset, 0, 0, 20),
          slider('radius', l.packRadius, 16, 0, 32, reset: true),
          if (kind == PieceKind.row)
            slider('fold', l.packFold, 0, 0, 900, step: 10),
        ],
        if (kind == PieceKind.field) ...[
          if (required)
            Text(
              l.packSourceRequired,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (!required)
            options('bind', l.packSourceField, {
              for (final f in TransitField.values.where(hosts.acceptsField))
                if (f != TransitField.stop) f.name: _fieldName(l, f),
            }),
          options('style', l.packStyle, {
            'body': l.packBody,
            'caption': l.packCaption,
            'title': l.packTitle,
            'headline': l.packHeadline,
          }),
          _choices(
            context,
            l.packTextWeight,
            'bold',
            {'': l.packAuto, 'true': l.packBold, 'false': l.packRegular},
            draft['bold']?.toString() ?? '',
            (v) => _write('bold', v.isEmpty ? null : v == 'true'),
          ),
          _choices(
            context,
            l.packAlign,
            'align',
            {
              '': l.packAuto,
              'start': l.packStart,
              'center': l.packCenter,
              'end': l.packEnd,
            },
            draft['align'] ?? '',
            (v) => _write('align', v.isEmpty ? null : v),
          ),
          slider(
            'size',
            l.packSize,
            switch (draft['style']) {
              'caption' => 12,
              'title' => 16,
              'headline' => 24,
              _ => 14,
            },
            12,
            34,
            reset: true,
          ),
        ],
        if (kind == PieceKind.button) ...[
          options('action', l.packToolAction, {
            for (final a in TransitAction.values.where(hosts.acceptsAction))
              a.name: a.label(l, arrival: scope == TransitScope.arrival),
          }),
          options('look', l.packAppearance, {
            'icon': l.packSymbol,
            'label': l.packLabelButton,
            'filled': l.packFilled,
          }),
        ],
        if (kind == PieceKind.eta) ...[
          options('times', l.packAppearance, {
            'filled': l.packFilled,
            'ring': l.packRing,
            'plain': l.packPlain,
          }),
          slider('size', l.packSize, 58, 48, 76),
        ],
        if (kind == PieceKind.icon) ...[
          options(
            'name',
            l.packSymbol,
            {
              'bus': l.transitBus,
              'stop': l.favoriteTypeBoarding,
              'clock': l.packTime,
              'arrow': l.packArrow,
              'transfer': l.packTransfer,
              'flag': l.packFlag,
              'walk': l.packWalk,
              'rail': l.packRail,
            },
            icons: {
              for (final glyph in PieceGlyph.values) glyph.name: glyph.icon,
            },
          ),
          slider('size', l.packSize, 22, 16, 40),
        ],
        if (kind == PieceKind.field || kind == PieceKind.icon)
          options('ink', l.packInkRole, {
            'normal': l.packRegular,
            'muted': l.packMuted,
            'accent': l.packAccent,
          }),
        if (kind == PieceKind.use)
          options('id', l.packReuse, {
            for (final name in widget.names) name: name,
          }),
        _choices(
          context,
          l.packWeight,
          'weight',
          {'': l.packAuto, for (var i = 1; i <= 6; i++) '$i': '$i'},
          draft['weight']?.toString() ?? '',
          (v) => _write('weight', int.tryParse(v)),
        ),
        if (!required) ...[
          _choices(
            context,
            l.packBranch,
            'when',
            {
              '': l.packAlways,
              for (final layer in widget.layers.entries)
                layer.key: l.packLayerChoice(layer.value),
              for (final test in TransitTest.values.where(hosts.acceptsTest))
                test.name: _testName(l, test),
            },
            inverted ? when!.substring(1) : when ?? '',
            (v) => _write(
              'when',
              v.isEmpty
                  ? null
                  : inverted
                  ? '!$v'
                  : v,
            ),
          ),
          if (when != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.packInverse),
              value: inverted,
              onChanged: (value) =>
                  _write('when', value ? '!$when' : when.substring(1)),
            ),
        ],
      ],
    );
  }
}
