part of 'pack_composer.dart';

class _BlockDialog extends StatefulWidget {
  const _BlockDialog({
    required this.original,
    required this.flags,
    required this.pages,
  });
  final _Json original;
  final Map<String, String> flags;
  final Map<String, String> pages;

  @override
  State<_BlockDialog> createState() => _BlockDialogState();
}

class _BlockDialogState extends State<_BlockDialog> {
  late final _Json _edit = jsonDecode(jsonEncode(widget.original)) as _Json;
  String get _type => _edit['type'] as String;
  String get _language =>
      Localizations.localeOf(context).languageCode == 'zh' ? 'zh' : 'en';
  List<String> get _items => (_edit['items'] as List).cast<String>();

  /// Literal text only; never turn a bound value into copied rider data.
  _Json? get _label {
    if (_type == 'toggle' || _edit['text'] != null) return _edit;
    if (_type == 'panel') {
      return (_edit['blocks'] as List)
          .cast<_Json>()
          .where((child) => child['text'] != null)
          .firstOrNull;
    }
    return null;
  }

  String get _field => _type == 'toggle' ? 'label' : 'text';

  String _caption(_Json label) {
    final value = label[_field];
    return value is String ? value : value[_language] as String;
  }

  void _setCaption(_Json label, String value) => setState(() {
    if (label[_field] is Map) {
      label[_field][_language] = value;
    } else {
      label[_field] = value;
    }
  });

  Widget _choice(String key, Map<String, String> values) => _Options(
    values: values,
    selected: _edit[key] ?? values.keys.first,
    onSelect: (value) => setState(() => _edit[key] = value),
  );

  Widget _visibility(AppLocalizations l10n) {
    final options = {
      '': l10n.packAlways,
      'hasFavorites': l10n.packIfSaved,
      '!hasFavorites': l10n.packIfEmpty,
      'dark': l10n.themeModeDark,
      '!dark': l10n.themeModeLight,
      'wide': l10n.packWide,
      '!wide': l10n.packNarrow,
      for (final flag in widget.flags.entries)
        if (flag.key != _edit['key']) ...{
          'flag.${flag.key}': '${flag.value} · ${l10n.packOn}',
          '!flag.${flag.key}': '${flag.value} · ${l10n.packOff}',
        },
    };
    return ExpansionTile(
      key: const ValueKey('pack-visibility'),
      tilePadding: EdgeInsets.zero,
      title: Text(l10n.packVisibility),
      subtitle: Text(options[_edit['when'] ?? ''] ?? l10n.packReference),
      children: [
        _Options(
          values: options,
          selected: _edit['when'] ?? '',
          onSelect: (value) => setState(() {
            if (value.isEmpty) {
              _edit.remove('when');
            } else {
              _edit['when'] = value;
            }
          }),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final targets = {
      for (final action in PackAction.values)
        if (action != PackAction.page) action.name: action.label(l10n),
      ...widget.pages,
    };
    final title = switch (_type) {
      'toggle' => l10n.packSwitch,
      'departures' => l10n.packDepartures,
      'actions' => l10n.packActions,
      'panel' => l10n.packPanel,
      'divider' => l10n.packDivider,
      _ => l10n.packText,
    };
    final label = _label;
    final valid =
        (label == null || _caption(label).trim().isNotEmpty) &&
        (_type != 'actions' || _items.isNotEmpty);
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (label != null)
              TextFormField(
                key: const ValueKey('pack-block-label'),
                initialValue: _caption(label),
                maxLength: _type == 'toggle' ? 64 : 140,
                onChanged: (value) => _setCaption(label, value),
              ),
            if (_type == 'toggle')
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.packInitiallyOn),
                value: _edit['initial'] ?? false,
                onChanged: (value) => setState(() => _edit['initial'] = value),
              ),
            if (_type == 'text')
              _choice('style', {
                'body': l10n.packBody,
                'title': l10n.packTitle,
                'headline': l10n.packHeadline,
                'eyebrow': l10n.packEyebrow,
              }),
            if (_type == 'panel')
              _choice('tone', {
                'card': l10n.packCards,
                'soft': l10n.packSoft,
                'ink': l10n.packInk,
              }),
            if (_type == 'actions') ...[
              _choice('layout', {
                'rows': l10n.packRows,
                'grid': l10n.packGrid,
                'pills': l10n.packPills,
              }),
              const Divider(height: 24),
              Wrap(
                spacing: 6,
                children: [
                  for (final entry in targets.entries)
                    FilterChip(
                      label: Text(entry.value),
                      selected: _items.contains(entry.key),
                      onSelected:
                          _items.length == 8 && !_items.contains(entry.key)
                          ? null
                          : (selected) => setState(() {
                              if (selected) {
                                _items.add(entry.key);
                              } else {
                                _items.remove(entry.key);
                              }
                            }),
                    ),
                ],
              ),
              if (_items.length > 1)
                _Order(
                  title: l10n.packActionOrder,
                  items: _items,
                  labels: targets,
                  onChange: (value) => setState(() => _edit['items'] = value),
                ),
            ],
            if (_type == 'departures') ...[
              _choice('layout', {
                'cards': l10n.packCards,
                'board': l10n.packBoard,
                'lines': l10n.packRows,
              }),
              _choice('times', {
                'filled': l10n.packFilled,
                'ring': l10n.packRing,
                'plain': l10n.packPlain,
              }),
              Text('${l10n.packLimitLabel}: ${_edit['limit'] ?? 4}'),
              Slider(
                min: 1,
                max: 8,
                divisions: 7,
                value: ((_edit['limit'] ?? 4) as int).toDouble(),
                onChanged: (value) =>
                    setState(() => _edit['limit'] = value.round()),
              ),
            ],
            _visibility(l10n),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('pack-block-save'),
          onPressed: valid ? () => Navigator.pop(context, _edit) : null,
          child: Text(l10n.commonDone),
        ),
      ],
    );
  }
}
