import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_files.dart';
import 'pack_messages.dart';
import 'pack_sample.dart';
import 'pack_composer.dart';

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
  String? _previewPage;
  PackFormatException? _error;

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
      _previewPage = null;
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
                              pageId: _json ? null : _previewPage,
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
              Expanded(
                child: _json
                    ? _raw(l10n, size)
                    : PackComposer(
                        draft: _draft,
                        onEdit: () => _change(() {}),
                        onPage: (page) => setState(() => _previewPage = page),
                      ),
              ),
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
              style: const TextStyle(
                fontFamily: 'monospace',
                fontFamilyFallback: [
                  'Menlo',
                  'Consolas',
                  'Roboto',
                  'Noto Sans TC',
                  'PingFang TC',
                  'Microsoft JhengHei',
                ],
                fontSize: 14,
              ),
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
                    builder: (_, value, _) => Row(
                      children: [
                        IconButton(
                          tooltip: l10n.commonUndo,
                          onPressed: value.canUndo ? _undo.undo : null,
                          icon: const Icon(Icons.undo_rounded),
                        ),
                        IconButton(
                          tooltip: l10n.packRedo,
                          onPressed: value.canRedo ? _undo.redo : null,
                          icon: const Icon(Icons.redo_rounded),
                        ),
                      ],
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
}
