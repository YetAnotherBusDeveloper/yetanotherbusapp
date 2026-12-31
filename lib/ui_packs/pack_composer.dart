import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_draft.dart';
import 'pack_flow_editor.dart';
import 'pack_messages.dart';
import 'pack_widgets.dart';
import 'transit_editor.dart';

part 'pack_block_dialog.dart';

typedef _Json = Map<String, dynamic>;

/// Changes only the detached visual draft. The parent owns validation,
/// preview, source editing, discard confirmation and installation.
class PackComposer extends StatefulWidget {
  const PackComposer({
    required this.draft,
    required this.onEdit,
    required this.onPage,
    super.key,
  });
  final Map<String, dynamic> draft;
  final VoidCallback onEdit;
  final ValueChanged<String> onPage;
  @override
  State<PackComposer> createState() => _PackComposerState();
}

class _PackComposerState extends State<PackComposer> {
  int _page = 0;
  int _revision = 0;
  final _history = PackDraftHistory();
  _Json get _draft => widget.draft;
  void _change(VoidCallback edit, {String? field}) {
    _history.beforeEdit(_draft, _page, field: field);
    edit();
    widget.onEdit();
  }

  void _restore({required bool redo}) {
    FocusScope.of(context).unfocus();
    _page = _history.restore(_draft, _page, redo: redo);
    _revision++;
    widget.onEdit();
    widget.onPage(_pages[_page]['id'] as String);
  }

  void _selectPage(int index) {
    setState(() => _page = index);
    widget.onPage(_pages[index]['id'] as String);
  }

  Future<void> _flowEditor() async {
    final oldId = _pages[_page]['id'];
    final oldLength = _pages.length;
    final result = await Navigator.of(context).push<_Json>(
      MaterialPageRoute(builder: (_) => PackFlowEditor(draft: _draft)),
    );
    if (!mounted || result == null) return;
    _change(() {
      _draft
        ..clear()
        ..addAll(result);
    });
    final same = _pages.indexWhere((page) => page['id'] == oldId);
    _selectPage(
      _pages.length > oldLength
          ? _pages.length - 1
          : same < 0
          ? 0
          : same,
    );
  }

  Future<void> _components() async {
    final l10n = AppLocalizations.of(context);
    final original = jsonEncode(_draft);
    late UiPack initial;
    try {
      initial = UiPack.decode(original);
    } on PackFormatException catch (error) {
      // The author may have removed the last departures block on another
      // page. Never silently discard a linked arrival template.
      if (error.issue != PackIssue.unreachable ||
          error.path != 'surfaces.arrival') {
        packFailure(context, error);
        return;
      }
      final attach = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(l10n.packArrival),
          content: Text(l10n.packTreeUnlinked),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.commonOkay),
            ),
          ],
        ),
      );
      if (!mounted || attach != true) return;
      final fixed = jsonDecode(original) as _Json;
      fixed['surfaces']['station'] = <String, dynamic>{};
      try {
        initial = UiPack.decode(jsonEncode(fixed));
      } on PackFormatException catch (other) {
        packFailure(context, other);
        return;
      }
    }
    if (!mounted) return;
    final result = await Navigator.of(context).push<_Json>(
      MaterialPageRoute(builder: (_) => TransitEditor(initial: initial)),
    );
    if (!mounted || result == null || jsonEncode(result) == original) return;
    _change(() {
      _draft
        ..clear()
        ..addAll(result);
    });
  }

  List<dynamic> get _pages => _draft['pages'] as List;
  List<dynamic> get _blocks => _pages[_page]['blocks'] as List;
  int? get _split => _pages[_page]['splitAfter'] as int?;
  _Json get _theme => _draft['theme'] as _Json? ?? const {};

  void _setStyle(String key, String value) => _change(() {
    _draft['theme'] = <String, dynamic>{..._theme, key: value};
  });

  Future<void> _selectColor(String? seed) async {
    final l10n = AppLocalizations.of(context);
    final custom = _theme.containsKey('light') || _theme.containsKey('dark');
    if (custom) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(l10n.packReplaceColors),
          content: Text(l10n.packReplaceColorsHint),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.commonOkay),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _change(() {
      _draft['theme'] = <String, dynamic>{
        for (final item in _theme.entries)
          if (!const {'seed', 'light', 'dark'}.contains(item.key))
            item.key: item.value,
        'seed': ?seed,
      };
    });
  }

  String get _language =>
      Localizations.localeOf(context).languageCode == 'zh' ? 'zh' : 'en';
  String _local(dynamic value) =>
      value is String ? value : value[_language] as String;

  void _writeLocal(_Json map, String key, String value) {
    if (map[key] is Map) {
      map[key][_language] = value;
    } else {
      map[key] = value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const seeds = [
      '#2451A6',
      '#007A69',
      '#A93F20',
      '#824199',
      '#81405B',
      '#3C535E',
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
      children: [
        Row(
          children: [
            Expanded(child: Text(l10n.packEditorHint)),
            IconButton(
              key: const ValueKey('pack-undo'),
              tooltip: l10n.commonUndo,
              onPressed: _history.canUndo ? () => _restore(redo: false) : null,
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              key: const ValueKey('pack-redo'),
              tooltip: l10n.packRedo,
              onPressed: _history.canRedo ? () => _restore(redo: true) : null,
              icon: const Icon(Icons.redo_rounded),
            ),
          ],
        ),
        Column(
          key: ValueKey(_revision),
          spacing: 8,
          children: [
            TextFormField(
              key: const ValueKey('pack-editor-name'),
              initialValue: _local(_draft['name']),
              decoration: InputDecoration(
                labelText: l10n.packName,
                counterText: '',
              ),
              onChanged: (value) => _change(
                () => _writeLocal(_draft, 'name', value),
                field: 'name',
              ),
              maxLength: 48,
            ),
            TextFormField(
              initialValue: _draft['author'] as String,
              decoration: InputDecoration(
                labelText: l10n.packAuthor,
                counterText: '',
              ),
              onChanged: (value) =>
                  _change(() => _draft['author'] = value, field: 'author'),
              maxLength: 40,
            ),
          ],
        ),
        _Section(
          title: l10n.packBlocks,
          children: [
            if (_pages.length > 1)
              _Options(
                values: {
                  for (final (i, page) in _pages.indexed)
                    '$i': _local(page['title']),
                },
                selected: '$_page',
                onSelect: (value) => _selectPage(int.parse(value)),
              ),
            for (final index in Iterable<int>.generate(_blocks.length)) ...[
              if (index == _split) _boundary(l10n, index),
              if (index > 0 && index != _split) const Divider(height: 1),
              _row(l10n, _blocks, index),
            ],
            OutlinedButton.icon(
              key: const ValueKey('pack-editor-add'),
              onPressed: _canAdd(_blocks) ? () => _add(_blocks) : null,
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.packAdd),
            ),
            if (_blocks.length > 1)
              SwitchListTile(
                key: const ValueKey('pack-split'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.packSplit),
                subtitle: Text(l10n.packSplitHint),
                value: _split != null,
                onChanged: (value) => _change(() {
                  final page = _pages[_page] as _Json;
                  if (value) {
                    page['splitAfter'] = (_blocks.length + 1) ~/ 2;
                  } else {
                    page.remove('splitAfter');
                  }
                }),
              ),
            ListTile(
              key: const ValueKey('pack-flow'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(l10n.packFlow),
              subtitle: Text(l10n.packPages(_pages.length)),
              onTap: _flowEditor,
              trailing: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        _Section(
          title: l10n.packAppearance,
          children: [
            Wrap(
              spacing: 4,
              children: [
                IconButton(
                  tooltip: l10n.packDefaultColor,
                  isSelected: _theme['seed'] == null,
                  onPressed: () => _selectColor(null),
                  icon: const Icon(Icons.color_lens_outlined),
                  selectedIcon: Icon(Icons.check_circle, color: colors.primary),
                ),
                for (final seed in seeds)
                  IconButton(
                    tooltip: seed,
                    isSelected: _theme['seed'] == seed,
                    icon: CircleAvatar(
                      radius: 17,
                      backgroundColor: Color(
                        0xff000000 | int.parse(seed.substring(1), radix: 16),
                      ),
                      child: _theme['seed'] == seed
                          ? const Icon(Icons.check, color: Colors.white)
                          : null,
                    ),
                    onPressed: () => _selectColor(seed),
                  ),
              ],
            ),
            Text(l10n.packSpacing, style: theme.textTheme.titleSmall),
            _Options(
              values: {
                'compact': l10n.packCompact,
                'regular': l10n.packRegular,
                'airy': l10n.packAiry,
              },
              selected: _theme['spacing'] ?? 'regular',
              onSelect: (value) => _setStyle('spacing', value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.packMotion),
              value: _theme['motion'] != 'none',
              onChanged: (enabled) =>
                  _setStyle('motion', enabled ? 'fade' : 'none'),
            ),
          ],
        ),
        _Section(
          title: l10n.packOtherScreens,
          children: [
            ListTile(
              key: const ValueKey('pack-components'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.view_quilt_outlined),
              title: Text(l10n.packWorkbench),
              subtitle: Text(l10n.packWorkbenchHint),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _components,
            ),
            _searchControls(l10n),
            _stationControls(l10n),
          ],
        ),
        Text(
          '${_draft['id']} v${_draft['version']}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _boundary(AppLocalizations l10n, int index) {
    void move(int delta) =>
        _change(() => _pages[_page]['splitAfter'] = index + delta);
    return Row(
      children: [
        const Icon(Icons.view_column_outlined),
        const SizedBox(width: 8),
        Expanded(child: Text(l10n.packSecondLane)),
        IconButton(
          key: const ValueKey('pack-split-up'),
          tooltip: l10n.packUp,
          onPressed: index == 1 ? null : () => move(-1),
          icon: const Icon(Icons.arrow_upward_rounded),
        ),
        IconButton(
          key: const ValueKey('pack-split-down'),
          tooltip: l10n.packDown,
          onPressed: index == _blocks.length - 1 ? null : () => move(1),
          icon: const Icon(Icons.arrow_downward_rounded),
        ),
      ],
    );
  }

  void _surface(String key, bool enabled, _Json initial) {
    _change(() {
      final surfaces = _draft['surfaces'] as _Json? ?? <String, dynamic>{};
      if (enabled) {
        surfaces[key] = initial;
      } else {
        surfaces.remove(key);
      }
      if (surfaces.isEmpty) {
        _draft.remove('surfaces');
      } else {
        _draft['surfaces'] = surfaces;
      }
    });
  }

  Widget _stationControls(AppLocalizations l10n) {
    final station = _draft['surfaces']?['station'] as _Json?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const ValueKey('pack-editor-station'),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.packStation),
          subtitle: Text(l10n.packStationHint),
          value: station != null,
          onChanged: (enabled) => _surface('station', enabled, {
            'sides': 'overview',
            'layout': 'board',
          }),
        ),
        if (station != null) ...[
          _Options(
            values: {
              'tabs': l10n.packStationTabs,
              'overview': l10n.packStationOverview,
            },
            selected: station['sides'] ?? 'tabs',
            onSelect: (value) => _change(() => station['sides'] = value),
          ),
          _Options(
            values: {
              'cards': l10n.packCards,
              'board': l10n.packBoard,
              'lines': l10n.packRows,
            },
            selected: station['layout'] ?? 'cards',
            onSelect: (value) => _change(() => station['layout'] = value),
          ),
          _Options(
            values: {
              'filled': l10n.packFilled,
              'ring': l10n.packRing,
              'plain': l10n.packPlain,
            },
            selected: station['times'] ?? 'filled',
            onSelect: (value) => _change(() => station['times'] = value),
          ),
        ],
      ],
    );
  }

  Widget _searchControls(AppLocalizations l10n) {
    final search = _draft['surfaces']?['search'] as _Json?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const ValueKey('pack-editor-search'),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.packSearch),
          subtitle: Text(l10n.packSearchHint),
          value: search != null,
          onChanged: (enabled) => _surface('search', enabled, {
            'input': 'bottom',
            'layout': 'lines',
          }),
        ),
        if (search != null) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.packInputBottom),
            value: search['input'] == 'bottom',
            onChanged: (bottom) =>
                _change(() => search['input'] = bottom ? 'bottom' : 'top'),
          ),
          _Options(
            values: {'cards': l10n.packCards, 'lines': l10n.packRows},
            selected: search['layout'] ?? 'cards',
            onSelect: (value) => _change(() => search['layout'] = value),
          ),
          _Options(
            values: {
              'leading': l10n.packBadgeStart,
              'trailing': l10n.packBadgeEnd,
              'above': l10n.packBadgeAbove,
            },
            selected: search['badge'] ?? 'leading',
            onSelect: (value) => _change(() => search['badge'] = value),
          ),
          _Order(
            title: l10n.packFieldOrder,
            items:
                (search['fields'] as List?)?.cast<String>() ??
                PackResultField.values.map((field) => field.name).toList(),
            labels: {
              'stop': l10n.packFieldStop,
              'route': l10n.packFieldRoute,
              'details': l10n.packFieldDetails,
            },
            onChange: (value) => _change(() => search['fields'] = value),
          ),
        ],
      ],
    );
  }

  String _describe(AppLocalizations l10n, _Json block) =>
      switch (block['type']) {
        'text' => switch (block['bind']) {
          'clock' => l10n.packTime,
          'favorites.count' => l10n.packCount,
          'regions.count' => l10n.packRegions,
          _ => _local(block['text']),
        },
        'actions' => '${l10n.packActions} ×${(block['items'] as List).length}',
        'departures' => '${l10n.packDepartures} · ${block['limit'] ?? 4}',
        'panel' => '${l10n.packPanel} ×${(block['blocks'] as List).length}',
        'toggle' => '${l10n.packSwitch} · ${_local(block['label'])}',
        _ => l10n.packDivider,
      };

  IconData _blockIcon(_Json block) => switch (block['type']) {
    'text' => switch (block['bind']) {
      'clock' => Icons.schedule_rounded,
      'favorites.count' => Icons.favorite_outline_rounded,
      'regions.count' => Icons.location_city_rounded,
      _ => Icons.title_rounded,
    },
    'actions' => Icons.touch_app_outlined,
    'departures' => Icons.departure_board_rounded,
    'panel' => Icons.crop_square_rounded,
    'toggle' => Icons.toggle_on_outlined,
    _ => Icons.horizontal_rule_rounded,
  };

  Iterable<_Json> get _allBlocks =>
      _pages.expand((page) => draftBlocks(page['blocks'] as List));

  bool _canAdd(List blocks) =>
      blocks.length < UiPack.maxSiblings &&
      _allBlocks.length < UiPack.maxBlocks;

  Future<void> _remove(List blocks, int index) async {
    final linked = dependentConditions(_pages, [blocks[index]]);
    if (linked.isNotEmpty) {
      final l10n = AppLocalizations.of(context);
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(l10n.commonDelete),
          content: Text(l10n.packUnlinkConditions),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.commonDelete),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _change(() {
      for (final link in linked) {
        link.remove('when');
      }
      blocks.removeAt(index);
      repairSplit(_pages[_page] as _Json);
    });
  }

  Widget _row(AppLocalizations l10n, List blocks, int index, {int? parent}) {
    final block = blocks[index] as _Json;
    final path = parent == null ? '$index' : '$parent-$index';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    void move(int offset) =>
        _change(() => blocks.insert(index + offset, blocks.removeAt(index)));
    final row = Row(
      children: [
        Expanded(
          child: InkWell(
            key: ValueKey('pack-block-$path'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => _configure(blocks, block, index: index),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                spacing: 14,
                children: [
                  Icon(_blockIcon(block), color: colors.primary, size: 22),
                  Expanded(
                    child: Text(
                      _describe(l10n, block),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey('pack-up-$path'),
          iconSize: 20,
          color: colors.onSurfaceVariant,
          tooltip: l10n.packUp,
          onPressed: index == 0 ? null : () => move(-1),
          icon: const Icon(Icons.arrow_upward_rounded),
        ),
        IconButton(
          key: ValueKey('pack-down-$path'),
          iconSize: 20,
          color: colors.onSurfaceVariant,
          tooltip: l10n.packDown,
          onPressed: index == blocks.length - 1 ? null : () => move(1),
          icon: const Icon(Icons.arrow_downward_rounded),
        ),
        IconButton(
          key: ValueKey('pack-delete-$path'),
          iconSize: 20,
          color: colors.onSurfaceVariant,
          tooltip: l10n.commonDelete,
          onPressed: () => _remove(blocks, index),
          icon: const Icon(Icons.delete_outline_rounded),
        ),
      ],
    );
    if (parent != null) return row;
    final children = block['blocks'] as List?;
    return KeyedSubtree(
      key: ObjectKey(block),
      child: children == null
          ? row
          : Column(
              children: [
                row,
                ExpansionTile(
                  key: ValueKey('pack-panel-$path'),
                  tilePadding: const EdgeInsetsDirectional.only(start: 36),
                  childrenPadding: const EdgeInsetsDirectional.only(start: 24),
                  shape: const Border(),
                  title: Text(l10n.packPanelContents),
                  children: [
                    for (var i = 0; i < children.length; i++)
                      _row(l10n, children, i, parent: index),
                    TextButton.icon(
                      key: ValueKey('pack-panel-add-$path'),
                      onPressed: _canAdd(children)
                          ? () => _add(children, nested: true)
                          : null,
                      icon: const Icon(Icons.add_rounded),
                      label: Text(l10n.packAdd),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Future<void> _add(List blocks, {bool nested = false}) async {
    final l10n = AppLocalizations.of(context);
    final options = <String, _Json>{
      l10n.packActions: {
        'type': 'actions',
        'items': ['search'],
      },
      l10n.packText: {'type': 'text', 'text': '', 'style': 'title'},
      if (!nested && !blocks.any((block) => block['type'] == 'departures'))
        l10n.packDepartures: {'type': 'departures', 'limit': 4},
      l10n.packTime: {'type': 'text', 'bind': 'clock', 'style': 'headline'},
      l10n.packCount: {'type': 'text', 'bind': 'favorites.count'},
      l10n.packRegions: {'type': 'text', 'bind': 'regions.count'},
      l10n.packDivider: {'type': 'divider'},
      l10n.packSwitch: {'type': 'toggle', 'key': _nextFlag(), 'label': ''},
      if (!nested && _allBlocks.length + 3 <= UiPack.maxBlocks)
        l10n.packPanel: {
          'type': 'panel',
          'tone': 'ink',
          'blocks': [
            {'type': 'text', 'style': 'title', 'text': ''},
            {'type': 'text', 'bind': 'clock', 'style': 'headline'},
          ],
        },
    };
    final block = await showDialog<_Json>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.packAdd),
        children: [
          for (final entry in options.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.value),
              child: Text(entry.key),
            ),
        ],
      ),
    );
    if (block == null || !mounted) return;
    if (block.containsKey('bind') || block['type'] == 'divider') {
      _change(() => blocks.add(block));
    } else {
      await _configure(blocks, block);
    }
  }

  Map<String, String> get _flags => {
    for (final block in _allBlocks)
      if (block['type'] == 'toggle')
        block['key'] as String: _local(block['label']),
  };

  String _nextFlag() {
    final flags = _flags;
    var n = 1;
    while (flags.containsKey('switch-$n')) {
      n++;
    }
    return 'switch-$n';
  }

  Future<void> _configure(List blocks, _Json original, {int? index}) async {
    final edit = await showDialog<_Json>(
      context: context,
      builder: (_) => _BlockDialog(
        original: original,
        flags: _flags,
        pages: {
          for (final page in _pages)
            if (page['id'] != _pages[_page]['id'])
              'page:${page['id']}': _local(page['title']),
        },
      ),
    );
    if (edit == null || !mounted) return;
    _change(() {
      if (index == null) {
        blocks.add(edit);
      } else {
        blocks[index] = edit;
      }
    });
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Material(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Options extends StatelessWidget {
  const _Options({
    required this.values,
    required this.selected,
    required this.onSelect,
  });
  final Map<String, String> values;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    children: [
      for (final entry in values.entries)
        ChoiceChip(
          selected: selected == entry.key,
          label: Text(entry.value),
          onSelected: (_) => onSelect(entry.key),
        ),
    ],
  );
}

class _Order extends StatelessWidget {
  const _Order({
    required this.title,
    required this.items,
    required this.labels,
    required this.onChange,
  });
  final String title;
  final List<String> items;
  final Map<String, String> labels;
  final ValueChanged<List<String>> onChange;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    void move(int index, int delta) {
      final result = [...items];
      result.insert(index + delta, result.removeAt(index));
      onChange(result);
    }

    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(title),
      children: [
        for (final (i, id) in items.indexed)
          Row(
            children: [
              Expanded(child: Text('${i + 1} · ${labels[id] ?? id}')),
              IconButton(
                key: ValueKey('pack-order-up-$id'),
                tooltip: l10n.packUp,
                onPressed: i == 0 ? null : () => move(i, -1),
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
              IconButton(
                tooltip: l10n.packDown,
                onPressed: i == items.length - 1 ? null : () => move(i, 1),
                icon: const Icon(Icons.arrow_downward_rounded),
              ),
            ],
          ),
      ],
    );
  }
}
