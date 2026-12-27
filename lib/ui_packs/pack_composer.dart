import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_flow_editor.dart';
import 'pack_widgets.dart';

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
  _Json get _draft => widget.draft;
  void _change(VoidCallback edit) {
    edit();
    widget.onEdit();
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

  List<dynamic> get _pages => _draft['pages'] as List;
  List<dynamic> get _blocks => _pages[_page]['blocks'] as List;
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
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 36),
      children: [
        Text(l10n.packEditorHint),
        const SizedBox(height: 16),
        TextFormField(
          key: const ValueKey('pack-editor-name'),
          initialValue: _local(_draft['name']),
          decoration: InputDecoration(labelText: l10n.packName),
          onChanged: (value) =>
              _change(() => _writeLocal(_draft, 'name', value)),
          maxLength: 48,
        ),
        TextFormField(
          initialValue: _draft['author'] as String,
          decoration: InputDecoration(labelText: l10n.packAuthor),
          onChanged: (value) => _change(() => _draft['author'] = value),
          maxLength: 40,
        ),
        Text(
          '${_draft['id']} · v${_draft['version']}',
          style: theme.textTheme.labelMedium,
        ),
        const SizedBox(height: 20),
        Text(l10n.packAppearance, style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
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
        const SizedBox(height: 8),
        Text(l10n.packSpacing, style: theme.textTheme.labelLarge),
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
        const Divider(height: 28),
        ListTile(
          key: const ValueKey('pack-flow'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.account_tree_outlined),
          title: Text(l10n.packFlow),
          subtitle: Text(l10n.packPages(_pages.length)),
          onTap: _flowEditor,
          trailing: const Icon(Icons.chevron_right),
        ),
        Text(l10n.packBlocks, style: theme.textTheme.titleMedium),
        if (_pages.length > 1)
          _Options(
            values: {
              for (final (i, page) in _pages.indexed)
                '$i': _local(page['title']),
            },
            selected: '$_page',
            onSelect: (value) => _selectPage(int.parse(value)),
          ),
        const SizedBox(height: 8),
        for (final (index, item) in _blocks.indexed)
          _row(l10n, index, item as _Json),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('pack-editor-add'),
          onPressed: _blocks.length < UiPack.maxSiblings ? _add : null,
          icon: const Icon(Icons.add_rounded),
          label: Text(l10n.packAdd),
        ),
        const Divider(height: 28),
        _searchControls(l10n),
        const Divider(height: 28),
        _stationControls(l10n),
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
        'actions' => '${l10n.packActions} · ${(block['items'] as List).length}',
        'departures' => '${l10n.packDepartures} · ${block['limit'] ?? 4}',
        'panel' => '${l10n.packPanel} · ${(block['blocks'] as List).length}',
        'toggle' => '${l10n.packSwitch} · ${_local(block['label'])}',
        _ => l10n.packDivider,
      };

  Widget _row(AppLocalizations l10n, int index, _Json block) {
    void move(int offset) =>
        _change(() => _blocks.insert(index + offset, _blocks.removeAt(index)));
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            Expanded(
              child: TextButton(
                key: ValueKey('pack-block-$index'),
                style: TextButton.styleFrom(alignment: Alignment.centerLeft),
                onPressed: () => _configure(block, index: index),
                child: Text(
                  _describe(l10n, block),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.packUp,
              onPressed: index == 0 ? null : () => move(-1),
              icon: const Icon(Icons.arrow_upward_rounded),
            ),
            IconButton(
              tooltip: l10n.packDown,
              onPressed: index == _blocks.length - 1 ? null : () => move(1),
              icon: const Icon(Icons.arrow_downward_rounded),
            ),
            IconButton(
              tooltip: l10n.commonDelete,
              onPressed: () => _change(() => _blocks.removeAt(index)),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _add() async {
    final l10n = AppLocalizations.of(context);
    final options = <String, _Json>{
      l10n.packActions: {
        'type': 'actions',
        'items': ['search'],
      },
      l10n.packText: {'type': 'text', 'text': '', 'style': 'title'},
      if (!_blocks.any((block) => block['type'] == 'departures'))
        l10n.packDepartures: {'type': 'departures', 'limit': 4},
      l10n.packTime: {'type': 'text', 'bind': 'clock', 'style': 'headline'},
      l10n.packCount: {'type': 'text', 'bind': 'favorites.count'},
      l10n.packRegions: {'type': 'text', 'bind': 'regions.count'},
      l10n.packDivider: {'type': 'divider'},
      l10n.packSwitch: {'type': 'toggle', 'key': _nextFlag(), 'label': ''},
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
      _change(() => _blocks.add(block));
    } else {
      await _configure(block);
    }
  }

  Map<String, String> get _flags {
    final flags = <String, String>{};
    void visit(List blocks) {
      for (final block in blocks) {
        if (block['type'] == 'toggle') {
          flags[block['key'] as String] = _local(block['label']);
        }
        if (block['type'] == 'panel') visit(block['blocks'] as List);
      }
    }

    for (final page in _pages) {
      visit(page['blocks'] as List);
    }
    return flags;
  }

  String _nextFlag() {
    final flags = _flags;
    var n = 1;
    while (flags.containsKey('switch-$n')) {
      n++;
    }
    return 'switch-$n';
  }

  Future<void> _configure(_Json original, {int? index}) async {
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
        _blocks.add(edit);
      } else {
        _blocks[index] = edit;
      }
    });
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
