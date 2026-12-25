import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/json_theme.dart';
import '../core/theme_skins.dart';
import '../l10n/app_localizations.dart';
import '../widgets/home_look_preview.dart';
import 'themes_screen.dart';

/// Writes a theme as JSON, with the front page in it above.
class ThemeEditorScreen extends StatefulWidget {
  const ThemeEditorScreen({required this.source, this.replaced, super.key});

  /// What to start with.
  final String source;

  /// The theme of the rider that this one takes the place of.
  final String? replaced;

  @override
  State<ThemeEditorScreen> createState() => _ThemeEditorScreenState();
}

class _ThemeEditorScreenState extends State<ThemeEditorScreen> {
  late final _text = _JsonController(text: widget.source.trim());
  final _focus = FocusNode();
  final _undo = UndoHistoryController();

  /// The last text that could be read.
  late String _shown = _text.text;
  late List<ThemeIssue> _issues = JsonTheme.parse(_text.text).issues;
  // Not read from the field when first needed, as it may have changed by then.
  late String _last;
  Brightness? _brightness;
  bool _isDone = false;

  bool get _isTooLong => _text.text.length > AppController.maxThemeLength;
  bool get _isBroken =>
      _isTooLong || _issues.any((issue) => issue.kind == ThemeIssueKind.syntax);
  bool get _isChanged => _text.text.trim() != widget.source.trim();

  @override
  void initState() {
    super.initState();
    _last = _text.text;
    _text.addListener(_read);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    _undo.dispose();
    super.dispose();
  }

  void _read() {
    // The cursor tells its moves here too.
    if (_text.text == _last) return;
    _last = _text.text;
    final (:theme, :issues) = JsonTheme.parse(_last);
    setState(() {
      _issues = issues;
      if (theme != null) _shown = _last;
    });
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.trim().isEmpty || !mounted) return;
    final pasted = tidyFence(text);
    _text.value = TextEditingValue(
      text: pasted,
      selection: const TextSelection.collapsed(offset: 0),
    );
  }

  void _insert(String text) {
    final selection = _text.selection;
    final old = _text.text;
    final start = selection.isValid ? selection.start : old.length;
    final end = selection.isValid ? selection.end : old.length;
    _text.value = TextEditingValue(
      text: old.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  Future<void> _save() async {
    final controller = AppControllerScope.read(context);
    final navigator = Navigator.of(context);
    setState(() => _isDone = true);
    await controller.saveOwnTheme(_text.text.trim(), replaced: widget.replaced);
    if (mounted) navigator.pop();
  }

  Future<void> _askToLeave() async {
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final leaves = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.themeEditorDiscardTitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.themeEditorDiscard),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(l10n.themeEditorKeep),
          ),
        ],
      ),
    );
    if (leaves != true || !mounted) return;
    setState(() => _isDone = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => navigator.pop());
  }

  void _showOptions() {
    final reference = themeReference(
      Localizations.localeOf(context).languageCode,
    ).trim();
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheet) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: .85,
          maxChildSize: .95,
          builder: (sheet, scroll) => ListView(
            controller: scroll,
            padding: EdgeInsets.fromLTRB(
              18,
              0,
              18,
              MediaQuery.paddingOf(sheet).bottom + 24,
            ),
            children: [
              Text(
                AppLocalizations.of(context).themeEditorOptions,
                style: Theme.of(
                  sheet,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 14),
              SelectableText.rich(
                TextSpan(children: jsonSpans(reference, Theme.of(sheet))),
                style: _codeStyle(Theme.of(sheet)).copyWith(fontSize: 13.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _describe(AppLocalizations l10n, ThemeIssue issue) =>
      switch (issue.kind) {
        ThemeIssueKind.syntax => l10n.themeIssueSyntax(issue.line),
        ThemeIssueKind.unknownKey when issue.hint.isEmpty =>
          l10n.themeIssueUnknownKey(issue.path),
        ThemeIssueKind.unknownKey => l10n.themeIssueUnknownKeyHint(
          issue.path,
          issue.hint,
        ),
        ThemeIssueKind.badColor => l10n.themeIssueBadColor(issue.path),
        ThemeIssueKind.badValue => l10n.themeIssueBadValue(
          issue.path,
          issue.hint,
        ),
        ThemeIssueKind.unknownVariable => l10n.themeIssueUnknownVariable(
          issue.path,
          issue.hint,
        ),
        ThemeIssueKind.lowContrast => l10n.themeIssueLowContrast(
          issue.path,
          issue.hint,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final brightness = _brightness ?? theme.brightness;
    final isFull = !AppControllerScope.of(
      context,
    ).canSaveOwnTheme(replaced: widget.replaced);
    final isTyping = MediaQuery.viewInsetsOf(context).bottom > 0;

    Widget buildPreview({bool isLow = false}) => Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.outlineVariant,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: ThemePreview(
                source: _shown,
                brightness: brightness,
                isLow: isLow,
              ),
            ),
          ),
        ),
        Positioned(
          right: 8,
          top: isLow ? 3 : null,
          bottom: isLow ? null : 8,
          child: IconButton.filled(
            style: isLow
                ? IconButton.styleFrom(
                    minimumSize: const Size(44, 28),
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  )
                : null,
            tooltip: brightness == Brightness.dark
                ? l10n.themeModeLight
                : l10n.themeModeDark,
            onPressed: () => setState(
              () => _brightness = brightness == Brightness.dark
                  ? Brightness.light
                  : Brightness.dark,
            ),
            icon: Icon(
              brightness == Brightness.dark
                  ? Icons.light_mode_rounded
                  : Icons.dark_mode_rounded,
            ),
          ),
        ),
      ],
    );

    final messages = [
      if (isFull) l10n.themeEditorFull(AppController.maxOwnThemes),
      if (_isTooLong) l10n.themeEditorTooLong,
      for (final issue in _issues) _describe(l10n, issue),
    ];
    final problems = messages.isEmpty
        ? const SizedBox.shrink()
        : ConstrainedBox(
            constraints: BoxConstraints(maxHeight: isTyping ? 64 : 104),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              children: [
                for (final message in messages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _isBroken
                              ? Icons.error_outline_rounded
                              : Icons.info_outline_rounded,
                          size: 19,
                          color: _isBroken ? colors.error : colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            message,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );

    final field = TextField(
      key: const ValueKey('theme-json'),
      controller: _text,
      focusNode: _focus,
      undoController: _undo,
      expands: true,
      maxLines: null,
      textAlignVertical: TextAlignVertical.top,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.none,
      autocorrect: false,
      enableSuggestions: false,
      // Curly quotes are no JSON.
      smartQuotesType: SmartQuotesType.disabled,
      smartDashesType: SmartDashesType.disabled,
      style: _codeStyle(theme),
      decoration: const InputDecoration(
        contentPadding: EdgeInsets.all(14),
        isDense: true,
      ),
    );

    // These take two or three taps on the keyboard of a phone.
    final keys = SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          ValueListenableBuilder(
            valueListenable: _undo,
            builder: (_, value, _) => IconButton(
              tooltip: l10n.commonUndo,
              onPressed: value.canUndo ? _undo.undo : null,
              icon: const Icon(Icons.undo_rounded),
            ),
          ),
          for (final key in const [
            '{',
            '}',
            '"',
            ':',
            ',',
            '#',
            r'$',
            '[',
            ']',
          ])
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                padding: EdgeInsets.zero,
              ),
              onPressed: () => _insert(key),
              child: Text(key, style: _codeStyle(theme).copyWith(fontSize: 20)),
            ),
        ],
      ),
    );

    return PopScope(
      canPop: _isDone || !_isChanged,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_askToLeave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.themeEditorTitle),
          actions: [
            IconButton(
              tooltip: l10n.themeEditorOptions,
              onPressed: _showOptions,
              icon: const Icon(Icons.menu_book_rounded),
            ),
            IconButton(
              tooltip: l10n.themeEditorPaste,
              onPressed: () => unawaited(_paste()),
              icon: const Icon(Icons.content_paste_rounded),
            ),
            const SizedBox(width: 4),
            FilledButton(
              key: const ValueKey('save-theme'),
              onPressed: _isBroken || isFull || _isDone
                  ? null
                  : () => unawaited(_save()),
              child: Text(l10n.themeEditorSave),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 720) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 0, 20),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          width: math.min(340, constraints.maxWidth * .4),
                          height: math.min(400, constraints.maxHeight),
                          child: buildPreview(),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          problems,
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                              child: field,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      // Less of it is seen while there is a keyboard.
                      height: isTyping
                          ? (constraints.maxWidth - 32) /
                                HomeLookPreview.lowSize.aspectRatio
                          : constraints.maxHeight * .46,
                      child: buildPreview(isLow: isTyping),
                    ),
                  ),
                  problems,
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        8,
                        16,
                        isTyping ? 0 : 12,
                      ),
                      child: field,
                    ),
                  ),
                  if (isTyping) keys,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

TextStyle _codeStyle(ThemeData theme) => TextStyle(
  fontFamily: switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => 'Menlo',
    TargetPlatform.windows => 'Consolas',
    _ => 'monospace',
  },
  fontFamilyFallback: const ['PingFang TC', 'Microsoft JhengHei', 'monospace'],
  fontSize: 14.5,
  height: 1.5,
  fontWeight: FontWeight.w500,
  color: theme.colorScheme.onSurface,
);

final _tokens = RegExp(
  r'(//[^\n]*|/\*[\s\S]*?\*/)' // 1: comment
  r'|("(?:\\.|[^"\\\n])*")(\s*:)?' // 2: text, 3: after a key
  r'|(-?\d+(?:\.\d+)?)', // 4: number
);

/// JSON with its keys in colour, and each colour on itself.
List<TextSpan> jsonSpans(String text, ThemeData theme) {
  final colors = theme.colorScheme;
  final keyStyle = TextStyle(
    color: colors.primary,
    fontWeight: FontWeight.w700,
  );
  final quiet = TextStyle(color: colors.onSurfaceVariant);
  final spans = <TextSpan>[];
  var end = 0;
  for (final match in _tokens.allMatches(text)) {
    if (match.start > end) {
      spans.add(TextSpan(text: text.substring(end, match.start), style: quiet));
    }
    end = match.end;
    final value = match[2];
    if (value == null) {
      spans.add(
        TextSpan(text: match[0], style: match[1] != null ? quiet : null),
      );
    } else if (match[3] != null) {
      spans
        ..add(TextSpan(text: value, style: keyStyle))
        ..add(TextSpan(text: match[3], style: quiet));
    } else {
      final color = parseThemeColor(value.substring(1, value.length - 1));
      spans.add(
        TextSpan(
          text: value,
          style: color == null
              ? null
              : TextStyle(
                  color: readableOn(Color.alphaBlend(color, colors.surface)),
                  backgroundColor: color,
                ),
        ),
      );
    }
  }
  if (end < text.length) {
    spans.add(TextSpan(text: text.substring(end), style: quiet));
  }
  return spans;
}

class _JsonController extends TextEditingController {
  _JsonController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // While a Chinese word is being typed, it is underlined.
    if (withComposing &&
        value.isComposingRangeValid &&
        !value.composing.isCollapsed) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return TextSpan(style: style, children: jsonSpans(text, Theme.of(context)));
  }
}
