import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_draft.dart';
import 'pack_messages.dart';
import 'pack_widgets.dart';

typedef _Json = Map<String, dynamic>;

/// A navigation edit is all-or-nothing. Page ids are stable when their title
/// or position changes. Detached edits never mutate the live pack or preview.
class PackFlow {
  PackFlow(Map<String, dynamic> draft)
    : _copy = jsonDecode(jsonEncode(draft)) as _Json;
  final _Json _copy;
  List<Map<String, dynamic>> get pages =>
      (_copy['pages'] as List).cast<_Json>();
  late final List<String> modes = List<String>.from(
    _copy['modes'] ?? UiPack.defaultModes,
  );
  late bool stack = _copy['navigation'] == 'stack';
  late bool express = _copy['surfaces']?['transit']?['mobile'] == 'express';
  late bool endRail = _copy['surfaces']?['transit']?['rail'] == 'end';

  String add(String title, PackPageIcon icon) {
    if (pages.length >= UiPack.maxPages) {
      throw const PackFormatException('pages', PackIssue.limit);
    }
    var i = 1;
    while (pages.any((p) => p['id'] == 'page-$i')) {
      i++;
    }
    final id = 'page-$i';
    pages.add({
      'id': id,
      'title': title,
      'icon': icon.name,
      'blocks': <dynamic>[
        <String, dynamic>{
          'type': 'actions',
          'items': ['search', 'map'],
        },
      ],
    });
    return id;
  }

  void remove(int index) {
    if (pages.length <= 1) return;
    final removed = pages.removeAt(index);
    final deleted = removed['id'];
    for (final block in dependentConditions(pages, removed['blocks'] as List)) {
      block.remove('when');
    }
    void clean(List blocks) {
      blocks.removeWhere((block) {
        if (block['type'] == 'panel') {
          clean(block['blocks'] as List);
          return (block['blocks'] as List).isEmpty;
        }
        if (block['type'] != 'actions') return false;
        final items = block['items'] as List;
        items.remove('page:$deleted');
        return items.isEmpty;
      });
    }

    for (final page in pages) {
      final blocks = page['blocks'] as List;
      clean(blocks);
      if (blocks.isEmpty) {
        blocks.add(<String, dynamic>{
          'type': 'actions',
          'items': ['search'],
        });
      }
      repairSplit(page);
    }
  }

  Map<String, dynamic> finish() {
    final result = jsonDecode(jsonEncode(_copy)) as _Json;
    result['navigation'] = stack ? 'stack' : 'tabs';
    result['modes'] = modes;
    if (express || endRail || result['surfaces']?['transit'] != null) {
      final surfaces = result['surfaces'] as _Json? ?? <String, dynamic>{};
      surfaces['transit'] = {
        'mobile': express ? 'express' : 'bar',
        'rail': endRail ? 'end' : 'start',
      };
      result['surfaces'] = surfaces;
    }
    if (stack) {
      // Preserve hand-authored paths, adding only missing entry points. Work
      // on a fresh copy so retrying a failed edit cannot accumulate links.
      final all = (result['pages'] as List).cast<_Json>();
      final seen = <String>{};
      final pending = <String>[all.first['id'] as String];
      void links(List blocks) {
        for (final block in blocks) {
          if (block['type'] == 'panel') links(block['blocks'] as List);
          if (block['type'] != 'actions') continue;
          for (final target in (block['items'] as List).cast<String>()) {
            if (target.startsWith('page:')) pending.add(target.substring(5));
          }
        }
      }

      while (pending.isNotEmpty) {
        final id = pending.removeLast();
        if (!seen.add(id)) continue;
        final page = all.where((item) => item['id'] == id).firstOrNull;
        if (page != null) links(page['blocks'] as List);
      }
      final missing = [
        for (final page in all)
          if (!seen.contains(page['id'])) 'page:${page['id']}',
      ];
      if (missing.isNotEmpty) {
        (all.first['blocks'] as List).add({
          'type': 'actions',
          'items': missing,
        });
      }
    }
    // Also checks for orphaned flag references, excessive links and size.
    return UiPack.decode(jsonEncode(result)).draft();
  }
}

class PackFlowEditor extends StatefulWidget {
  const PackFlowEditor({required this.draft, super.key});
  final Map<String, dynamic> draft;

  @override
  State<PackFlowEditor> createState() => _PackFlowEditorState();
}

class _PackFlowEditorState extends State<PackFlowEditor> {
  late final _flow = PackFlow(widget.draft);
  String get _lang =>
      Localizations.localeOf(context).languageCode == 'zh' ? 'zh' : 'en';
  String _title(_Json page) => page['title'] is String
      ? page['title'] as String
      : page['title'][_lang] as String;

  void _save() {
    try {
      final document = _flow.finish();
      Navigator.pop(context, document);
    } on PackFormatException catch (error) {
      packFailure(context, error);
    }
  }

  Future<void> _page([_Json? page]) async {
    final l10n = AppLocalizations.of(context);
    var name = page == null ? '' : _title(page);
    var icon =
        PackPageIcon.values.asNameMap()[page?['icon']] ?? PackPageIcon.page;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(page == null ? l10n.packAddPage : l10n.packPageTitle),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const ValueKey('pack-page-name'),
                  initialValue: name,
                  maxLength: 32,
                  decoration: InputDecoration(labelText: l10n.packPageTitle),
                  onChanged: (value) => update(() => name = value),
                ),
                Wrap(
                  children: [
                    for (final option in PackPageIcon.values)
                      IconButton(
                        tooltip: switch (option) {
                          PackPageIcon.page => l10n.packPageTitle,
                          PackPageIcon.bus => l10n.transitBus,
                          PackPageIcon.rail => l10n.transitTra,
                          PackPageIcon.clock => l10n.packTime,
                          PackPageIcon.walk => l10n.homeNearbyTitle,
                          PackPageIcon.bike => l10n.transitYouBike,
                        },
                        icon: Icon(option.icon),
                        color: option == icon
                            ? Theme.of(context).colorScheme.primary
                            : null,
                        style: IconButton.styleFrom(
                          backgroundColor: option == icon
                              ? Theme.of(context).colorScheme.primaryContainer
                              : null,
                        ),
                        onPressed: () => update(() => icon = option),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              key: const ValueKey('pack-save-page'),
              onPressed: name.trim().isEmpty || name.length > 32
                  ? null
                  : () => Navigator.pop(context, true),
              child: Text(l10n.commonDone),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    setState(() {
      if (page == null) {
        _flow.add(name.trim(), icon);
      } else {
        page['icon'] = icon.name;
        if (page['title'] is Map) {
          page['title'][_lang] = name.trim();
        } else {
          page['title'] = name.trim();
        }
      }
    });
  }

  Future<void> _remove(int index) async {
    final l10n = AppLocalizations.of(context);
    final linked = dependentConditions(
      _flow.pages,
      _flow.pages[index]['blocks'] as List,
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(_title(_flow.pages[index])),
        content: Text(
          linked.isEmpty
              ? l10n.packRemovePage
              : '${l10n.packRemovePage}\n\n${l10n.packUnlinkConditions}',
        ),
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
    if (mounted && ok == true) setState(() => _flow.remove(index));
  }

  Widget _move<T>(List<T> list, int index, String key) {
    final l10n = AppLocalizations.of(context);
    void move(int offset) =>
        setState(() => list.insert(index + offset, list.removeAt(index)));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('move-up-$key'),
          tooltip: l10n.packUp,
          onPressed: index == 0 ? null : () => move(-1),
          icon: const Icon(Icons.arrow_upward),
        ),
        IconButton(
          key: ValueKey('move-down-$key'),
          tooltip: l10n.packDown,
          onPressed: index == list.length - 1 ? null : () => move(1),
          icon: const Icon(Icons.arrow_downward),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.packFlow),
        actions: [
          IconButton(
            key: const ValueKey('pack-save-flow'),
            onPressed: _save,
            tooltip: l10n.commonDone,
            icon: const Icon(Icons.check_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                SwitchListTile(
                  key: const ValueKey('pack-flow-stack'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.packStack),
                  subtitle: Text(l10n.packStackHint),
                  value: _flow.stack,
                  onChanged: (value) => setState(() => _flow.stack = value),
                ),
                for (final (index, page) in _flow.pages.indexed)
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () => _page(page),
                          style: TextButton.styleFrom(
                            alignment: Alignment.centerLeft,
                          ),
                          child: Text('${index + 1} · ${_title(page)}'),
                        ),
                      ),
                      _move(_flow.pages, index, page['id'] as String),
                      IconButton(
                        tooltip: l10n.commonDelete,
                        onPressed: _flow.pages.length == 1
                            ? null
                            : () => _remove(index),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('pack-add-page'),
                  onPressed: _flow.pages.length < UiPack.maxPages
                      ? () => _page()
                      : null,
                  icon: const Icon(Icons.add),
                  label: Text(l10n.packAddPage),
                ),
                const Divider(height: 32),
                Text(
                  l10n.packModeOrder,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final (index, name) in _flow.modes.indexed)
                  Row(
                    children: [
                      Icon(
                        name == 'bus'
                            ? Icons.directions_bus_rounded
                            : PackAction.values.byName(name).icon,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          name == 'bus'
                              ? l10n.transitBus
                              : PackAction.values.byName(name).label(l10n),
                        ),
                      ),
                      _move(_flow.modes, index, 'mode-$name'),
                    ],
                  ),
                SwitchListTile(
                  key: const ValueKey('pack-express'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.packExpress),
                  subtitle: Text(l10n.packExpressHint),
                  value: _flow.express,
                  onChanged: (value) => setState(() => _flow.express = value),
                ),
                SwitchListTile(
                  key: const ValueKey('pack-end-rail'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.packEndRail),
                  value: _flow.endRail,
                  onChanged: (value) => setState(() => _flow.endRail = value),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
