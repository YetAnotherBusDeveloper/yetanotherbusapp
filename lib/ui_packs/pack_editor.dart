import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_files.dart';
import 'pack_messages.dart';
import 'pack_sample.dart';
import 'pack_widgets.dart';

typedef _Json = Map<String, dynamic>;

/// Edit a detached document, never installed state. Visual mode starts from
/// validated JSON only and preserves properties it doesn't expose. Both paths
/// go through the production decoder before offering a preview.
class PackEditorScreen extends StatefulWidget {
  const PackEditorScreen({
    required this.onPreview,
    this.from,
    this.update = false,
    this.startWithJson = false,
    this.initialSource,
    super.key,
  });

  final UiPack? from;
  final bool update;
  final bool startWithJson;
  final String? initialSource;
  final void Function(UiPack, bool converted) onPreview;

  @override
  State<PackEditorScreen> createState() => _PackEditorScreenState();
}

class _PackEditorScreenState extends State<PackEditorScreen> {
  late final _source = TextEditingController(text: widget.initialSource);
  final _undo = UndoHistoryController();
  Timer? _debounce;
  UiPack? _lastValid;
  bool _converted = false;
  bool _cleaned = false;
  bool _rejectedPaste = false;
  bool _initialized = false;
  bool? _showLive;
  Brightness? _brightness;
  late final String _id = 'local.${DateTime.now().microsecondsSinceEpoch}';
  late bool _json = widget.startWithJson;
  late _Json _draft = _initialDraft();
  bool _dirty = false;
  bool _discarding = false;
  bool _picking = false;
  int _page = 0;
  PackFormatException? _error;

  List<dynamic> get _pages => _draft['pages'] as List;
  List<dynamic> get _blocks => _pages[_page]['blocks'] as List;
  _Json get _theme => _draft['theme'] ??= <String, dynamic>{};
  String get _language =>
      Localizations.localeOf(context).languageCode == 'zh' ? 'zh' : 'en';
  String _local(dynamic value) =>
      value is String ? value : value[_language] as String;

  _Json _initialDraft() {
    final base = widget.from;
    if (base != null) {
      final copy = base.draft();
      if (widget.update) {
        copy['version'] = base.version + 1;
      } else {
        copy.addAll({'id': _id, 'author': 'Local', 'version': 1});
      }
      return copy;
    }
    final l10n = AppLocalizations.of(context);
    return {
      'schema': UiPack.schema,
      'version': 1,
      'id': _id,
      'name': l10n.packNewName,
      'author': 'Local',
      'pages': <dynamic>[
        <String, dynamic>{
          'id': 'home',
          'title': l10n.transitBus,
          'blocks': <dynamic>[
            <String, dynamic>{
              'type': 'text',
              'style': 'headline',
              'bind': 'clock',
            },
            <String, dynamic>{
              'type': 'actions',
              'layout': 'grid',
              'items': ['search', 'nearby'],
            },
            <String, dynamic>{
              'type': 'departures',
              'layout': 'board',
              'limit': 3,
            },
          ],
        },
      ],
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    if (!_json || _source.text.isNotEmpty) _compile();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _undo.dispose();
    _source.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _dirty = true;
    _error = null;
    _rejectedPaste = false;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted) {
        setState(() {
          _compile();
        });
      }
    });
  });

  void _writeLocal(_Json map, String key, String value) {
    if (map[key] is Map) {
      map[key][_language] = value;
    } else {
      map[key] = value;
    }
  }

  /// Retain the last good *picture*, never an installable last good draft.
  /// An explicit preview always compiles again, even inside the debounce window.
  UiPack? _compile() {
    if (_rejectedPaste) return null;
    try {
      if (_json) {
        final result = PackImport.parse(_source.text);
        _lastValid = result.pack;
        _converted = result.convertedTheme;
        _cleaned = result.cleaned;
      } else {
        _lastValid = UiPack.decode(jsonEncode(_draft));
      }
      _error = null;
      return _lastValid;
    } on PackFormatException catch (error) {
      _error = error;
      return null;
    }
  }

  UiPack? _validate() {
    FocusScope.of(context).unfocus();
    _debounce?.cancel();
    UiPack? result;
    setState(() => result = _compile());
    return result;
  }

  void _preview() {
    final result = _validate();
    if (result != null) widget.onPreview(result, _converted);
  }

  Future<void> _pick() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final raw = await PackFiles.pick();
      if (!mounted || raw == null || !_json || _source.text.isNotEmpty) return;
      _change(() => _source.text = raw);
      _preview();
    } on PackFormatException catch (error) {
      if (mounted) setState(() => _error = error);
    } catch (_) {
      if (mounted) {
        packNotice(context, AppLocalizations.of(context).packFileError);
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _switch() {
    FocusScope.of(context).unfocus();
    if (_json) {
      final pack = _validate();
      if (pack == null) return;
      _draft = pack.draft();
      _page = 0;
    } else {
      final pretty = const JsonEncoder.withIndent('  ').convert(_draft);
      _source.text = utf8.encode(pretty).length <= UiPack.maxBytes
          ? pretty
          : jsonEncode(_draft);
    }
    setState(() {
      _error = null;
      _json = !_json;
    });
  }

  Future<void> _discard() async {
    if (_discarding) return;
    _discarding = true;
    final l10n = AppLocalizations.of(context);
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.packDiscard),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.packDiscardAction),
          ),
        ],
      ),
    );
    _discarding = false;
    if (mounted && discard == true) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopScope<void>(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _dirty) _discard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_json ? l10n.packSource : l10n.packEdit),
          actions: [
            IconButton(
              key: const ValueKey('pack-live-toggle'),
              tooltip: l10n.packLive,
              onPressed: () => setState(
                () => _showLive =
                    !(_showLive ??
                        (_json || MediaQuery.sizeOf(context).width >= 840)),
              ),
              icon: const Icon(Icons.view_sidebar_outlined),
            ),
            IconButton(
              key: const ValueKey('pack-editor-switch'),
              tooltip: _json ? l10n.packEdit : l10n.packSource,
              onPressed: _switch,
              icon: Icon(
                _json
                    ? Icons.dashboard_customize_outlined
                    : Icons.data_object_rounded,
              ),
            ),
            IconButton(
              key: const ValueKey('pack-editor-preview'),
              tooltip: l10n.packPreview,
              icon: const Icon(Icons.visibility_outlined),
              onPressed: _rejectedPaste ? null : _preview,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: LayoutBuilder(builder: _layout),
            ),
          ),
        ),
      ),
    );
  }

  Widget _layout(BuildContext context, BoxConstraints size) {
    final l10n = AppLocalizations.of(context);
    final wide = size.maxWidth >= 840;
    final pack = _lastValid;
    final error = _error;
    final status = error != null
        ? validationMessage(l10n, error)
        : _converted
        ? l10n.packConverted
        : _cleaned
        ? l10n.packCleaned
        : null;
    final live =
        (_showLive ?? (wide || _json)) && (wide || size.maxHeight > 540);
    final dark =
        (_brightness ?? Theme.of(context).brightness) == Brightness.dark;
    return Flex(
      direction: wide ? Axis.horizontal : Axis.vertical,
      children: [
        if (live && pack != null)
          SizedBox(
            width: wide ? 380 : double.infinity,
            height: wide ? double.infinity : size.maxHeight * .35,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          error == null ? l10n.packSample : l10n.packLastValid,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: dark
                            ? l10n.themeModeLight
                            : l10n.themeModeDark,
                        icon: Icon(
                          dark
                              ? Icons.light_mode_outlined
                              : Icons.dark_mode_outlined,
                        ),
                        onPressed: () => setState(
                          () => _brightness = dark
                              ? Brightness.light
                              : Brightness.dark,
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: ExcludeSemantics(
                        child: IgnorePointer(
                          child: TickerMode(
                            enabled: false,
                            child: PackSample(
                              key: const ValueKey('pack-editor-live'),
                              pack: pack,
                              brightness: _brightness,
                              open: (_) {},
                              empty: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          key: const ValueKey('pack-editor-fields'),
          child: Column(
            children: [
              if (status != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: size.maxHeight * .24),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 6,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        status,
                        style: TextStyle(
                          color: error == null
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                ),
              Expanded(child: _json ? _raw(l10n, size) : _visual(l10n)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _raw(AppLocalizations l10n, BoxConstraints size) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (MediaQuery.viewInsetsOf(context).bottom == 0 &&
              size.maxHeight > 280) ...[
            if (_source.text.isEmpty)
              Text(
                l10n.packInputHint,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            if (_source.text.isEmpty)
              TextButton.icon(
                onPressed: _picking ? null : _pick,
                icon: const Icon(Icons.folder_open_rounded),
                label: Text(l10n.packOpenFile),
              ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: TextField(
              key: const ValueKey('pack-json'),
              controller: _source,
              undoController: _undo,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
              textAlignVertical: TextAlignVertical.top,
              expands: true,
              maxLines: null,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              decoration: InputDecoration(hintText: l10n.packInput),
              inputFormatters: [
                TextInputFormatter.withFunction((oldValue, next) {
                  // Never silently accept a truncated paste.
                  if (next.text.length <= UiPack.maxBytes) return next;
                  _debounce?.cancel();
                  setState(() {
                    _rejectedPaste = true;
                    _error = const PackFormatException(r'$', PackIssue.limit);
                  });
                  return oldValue;
                }),
              ],
              onChanged: (_) => _change(() {}),
            ),
          ),
          if (size.maxHeight >= 260)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  ValueListenableBuilder(
                    valueListenable: _undo,
                    builder: (_, value, _) => IconButton(
                      tooltip: l10n.commonUndo,
                      onPressed: value.canUndo ? _undo.undo : null,
                      icon: const Icon(Icons.undo_rounded),
                    ),
                  ),
                  for (final token in const [
                    '{',
                    '}',
                    '"',
                    ':',
                    ',',
                    '[',
                    ']',
                    '#',
                  ])
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => _insert(token),
                      child: Text(token),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _insert(String token) {
    final selection = _source.selection;
    final text = _source.text;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    if (text.length - (end - start) + token.length > UiPack.maxBytes) return;
    _change(
      () => _source.value = TextEditingValue(
        text: text.replaceRange(start, end, token),
        selection: TextSelection.collapsed(offset: start + token.length),
      ),
    );
  }

  Widget _visual(AppLocalizations l10n) {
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
              onPressed: () => _change(() => _theme.remove('seed')),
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
                onPressed: () => _change(() => _theme['seed'] = seed),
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
          onSelect: (value) => _change(() => _theme['spacing'] = value),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.packMotion),
          value: _theme['motion'] != 'none',
          onChanged: (enabled) =>
              _change(() => _theme['motion'] = enabled ? 'fade' : 'none'),
        ),
        const Divider(height: 28),
        Text(l10n.packBlocks, style: theme.textTheme.titleMedium),
        if (_pages.length > 1)
          _Options(
            values: {
              for (final (i, page) in _pages.indexed)
                '$i': _local(page['title']),
            },
            selected: '$_page',
            onSelect: (value) => setState(() => _page = int.parse(value)),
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
          onChanged: (enable) => _change(() {
            if (!enable) {
              _draft.remove('surfaces');
            } else {
              _draft['surfaces'] = <String, dynamic>{
                'search': <String, dynamic>{
                  'input': 'bottom',
                  'layout': 'lines',
                },
              };
            }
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
    final editable =
        block['type'] == 'actions' ||
        block['type'] == 'departures' ||
        block['text'] != null;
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
                onPressed: editable
                    ? () => _configure(block, index: index)
                    : _switch,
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

  Future<void> _configure(_Json original, {int? index}) async {
    final l10n = AppLocalizations.of(context);
    final edit = jsonDecode(jsonEncode(original)) as _Json;
    final type = edit['type'];
    final actions = type == 'actions';
    final text = type == 'text';
    final targets = {
      for (final action in PackAction.values)
        if (action != PackAction.page) action.name: action.label(l10n),
      for (final page in _pages) 'page:${page['id']}': _local(page['title']),
    };
    final items = (edit['items'] as List?)?.cast<String>() ?? <String>[];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final valid =
              (!text || _local(edit['text']).trim().isNotEmpty) &&
              (!actions || items.isNotEmpty);
          return AlertDialog(
            scrollable: true,
            title: Text(
              text
                  ? l10n.packText
                  : actions
                  ? l10n.packActions
                  : l10n.packDepartures,
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (text)
                    TextFormField(
                      initialValue: _local(edit['text']),
                      maxLength: 140,
                      onChanged: (value) =>
                          update(() => _writeLocal(edit, 'text', value)),
                    )
                  else
                    _Options(
                      values: actions
                          ? {
                              'rows': l10n.packRows,
                              'grid': l10n.packGrid,
                              'pills': l10n.packPills,
                            }
                          : {
                              'cards': l10n.packCards,
                              'board': l10n.packBoard,
                              'lines': l10n.packRows,
                            },
                      selected: edit['layout'] ?? (actions ? 'rows' : 'cards'),
                      onSelect: (value) => update(() => edit['layout'] = value),
                    ),
                  if (actions) ...[
                    const Divider(height: 24),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final entry in targets.entries)
                          FilterChip(
                            label: Text(entry.value),
                            selected: items.contains(entry.key),
                            onSelected:
                                items.length == 8 && !items.contains(entry.key)
                                ? null
                                : (selected) => update(() {
                                    if (selected) {
                                      items.add(entry.key);
                                    } else {
                                      items.remove(entry.key);
                                    }
                                  }),
                          ),
                      ],
                    ),
                  ],
                  if (type == 'departures') ...[
                    _Options(
                      values: {
                        'filled': l10n.packFilled,
                        'ring': l10n.packRing,
                        'plain': l10n.packPlain,
                      },
                      selected: edit['times'] ?? 'filled',
                      onSelect: (value) => update(() => edit['times'] = value),
                    ),
                    Text('${l10n.packLimitLabel}: ${edit['limit'] ?? 4}'),
                    Slider(
                      min: 1,
                      max: 8,
                      divisions: 7,
                      value: ((edit['limit'] ?? 4) as int).toDouble(),
                      onChanged: (value) =>
                          update(() => edit['limit'] = value.round()),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.commonCancel),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(context, true) : null,
                child: Text(l10n.commonDone),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;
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
