import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/local_data_gate.dart';

class FavoriteGroupDraft {
  const FavoriteGroupDraft({required this.name, required this.kind});

  final String name;
  final FavoriteGroupKind kind;
}

String resolveDefaultFavoriteGroupName(
  AppLocalizations l10n,
  FavoriteGroupKind kind, {
  Iterable<String> existingGroupNames = const <String>[],
}) {
  final existing = existingGroupNames.map((name) => name.trim()).toSet();
  final base = localizedFavoriteGroupKind(l10n, kind).trim();
  final fallbackBase = base.isEmpty ? l10n.favoriteGroupAddTitle : base;
  if (!existing.contains(fallbackBase)) {
    return fallbackBase;
  }
  var suffix = 2;
  while (existing.contains('$fallbackBase $suffix')) {
    suffix += 1;
  }
  return '$fallbackBase $suffix';
}

Future<FavoriteGroupDraft?> showFavoriteGroupDialog(
  BuildContext context, {
  FavoriteGroupKind initialKind = FavoriteGroupKind.boarding,
  FavoriteItemType? compatibleItemType,
  Iterable<String> existingGroupNames = const <String>[],
}) {
  final selectableKinds = compatibleItemType == null
      ? FavoriteGroupKind.values
      : FavoriteGroupKind.values
            .where((kind) => kind.acceptsType(compatibleItemType))
            .toList(growable: false);
  return showDialog<FavoriteGroupDraft>(
    context: context,
    builder: (context) => _FavoriteGroupDialog(
      initialKind: initialKind,
      selectableKinds: selectableKinds,
      existingGroupNames: existingGroupNames,
    ),
  );
}

class _FavoriteGroupDialog extends StatefulWidget {
  const _FavoriteGroupDialog({
    required this.initialKind,
    required this.selectableKinds,
    required this.existingGroupNames,
  });

  final FavoriteGroupKind initialKind;
  final List<FavoriteGroupKind> selectableKinds;
  final Iterable<String> existingGroupNames;

  @override
  State<_FavoriteGroupDialog> createState() => _FavoriteGroupDialogState();
}

class _FavoriteGroupDialogState extends State<_FavoriteGroupDialog> {
  late final TextEditingController _textController;
  late FavoriteGroupKind _selectedKind;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController();
    _selectedKind = widget.initialKind;
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _submit(String defaultName) {
    final typed = _textController.text.trim();
    final resolvedName = typed.isEmpty ? defaultName : typed;
    Navigator.of(
      context,
    ).pop(FavoriteGroupDraft(name: resolvedName, kind: _selectedKind));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final defaultName = resolveDefaultFavoriteGroupName(
      l10n,
      _selectedKind,
      existingGroupNames: widget.existingGroupNames,
    );
    return AlertDialog(
      title: Text(l10n.favoriteGroupAddTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _textController,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(defaultName),
            decoration: InputDecoration(
              labelText: l10n.favoriteGroupNameLabel,
              hintText: defaultName,
            ),
          ),
          const SizedBox(height: 16),
          AppDropdownFormField<FavoriteGroupKind>(
            initialValue: _selectedKind,
            decoration: InputDecoration(
              labelText: l10n.favoriteGroupCategoryLabel,
            ),
            items: widget.selectableKinds
                .map(
                  (kind) => DropdownMenuItem(
                    value: kind,
                    child: Text(localizedFavoriteGroupKind(l10n, kind)),
                  ),
                )
                .toList(growable: false),
            onChanged: (kind) {
              if (kind != null) {
                setState(() => _selectedKind = kind);
              }
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => _submit(defaultName),
          child: Text(l10n.favoriteGroupAddAction),
        ),
      ],
    );
  }
}

class FavoriteGroupsScreen extends StatelessWidget {
  const FavoriteGroupsScreen({super.key});

  @override
  Widget build(BuildContext context) => LocalDataGate(
    domain: AppLocalData.favorites,
    title: AppLocalizations.of(context).favoriteGroupsTitle,
    child: const _FavoriteGroupsView(),
  );
}

class _FavoriteGroupsView extends StatelessWidget {
  const _FavoriteGroupsView();

  Future<void> _showAddGroupDialog(BuildContext context) async {
    final controller = AppControllerScope.read(context);
    final l10n = AppLocalizations.of(context);
    final draft = await showFavoriteGroupDialog(
      context,
      existingGroupNames: controller.favoriteGroupNames,
    );
    if (draft == null) {
      return;
    }
    if (controller.favoriteGroups.containsKey(draft.name)) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.favoriteGroupDuplicate)));
      }
      return;
    }
    await controller.addFavoriteGroup(draft.name, kind: draft.kind);
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final l10n = AppLocalizations.of(context);
    final groups = controller.favoriteGroupNames;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.favoriteGroupsTitle),
        actions: [
          IconButton(
            tooltip: l10n.favoriteGroupAddAction,
            onPressed: () => _showAddGroupDialog(context),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: groups.isEmpty
          ? Center(child: Text(l10n.favoriteGroupsEmpty))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  itemCount: groups.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final group = groups[index];
                    final count = controller.favoriteGroups[group]?.length ?? 0;
                    final kind = controller.favoriteGroupKind(group);
                    return Dismissible(
                      key: ValueKey(group),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Icon(
                          Icons.delete_outline_rounded,
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                      confirmDismiss: (_) async {
                        final shouldDelete = await showDialog<bool>(
                          context: context,
                          builder: (context) {
                            return AlertDialog(
                              title: Text(l10n.favoriteGroupDeleteTitle),
                              content: Text(
                                l10n.favoriteGroupDeletePrompt(group),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.of(context).pop(false),
                                  child: Text(l10n.commonCancel),
                                ),
                                FilledButton(
                                  onPressed: () =>
                                      Navigator.of(context).pop(true),
                                  child: Text(l10n.commonDelete),
                                ),
                              ],
                            );
                          },
                        );
                        return shouldDelete ?? false;
                      },
                      onDismissed: (_) async {
                        await controller.deleteFavoriteGroup(group);
                      },
                      child: Card(
                        child: ListTile(
                          title: Text(group),
                          subtitle: Text(
                            l10n.favoriteGroupSummary(
                              localizedFavoriteGroupKind(l10n, kind),
                              count,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
    );
  }
}
