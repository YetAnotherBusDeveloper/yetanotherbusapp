import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_theme.dart';
import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/json_theme.dart';
import '../core/theme_skins.dart';
import '../l10n/app_localizations.dart';
import '../widgets/settings_scaffold.dart';
import 'home_favorites_view.dart';
import 'theme_editor_screen.dart';

Future<void> openThemesScreen(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/themes'),
        builder: (_) => const ThemesScreen(),
      ),
    );

String themeNameOf(BuildContext context, String source) {
  if (source.isEmpty) return 'YABus';
  final name = jsonThemeOf(
    source,
  )?.nameFor(Localizations.localeOf(context).languageCode);
  return name == null || name.isEmpty
      ? AppLocalizations.of(context).themesUntitled
      : name;
}

/// Every look as a small front page. A tap puts it on.
class ThemesScreen extends StatelessWidget {
  const ThemesScreen({super.key});

  void _open(BuildContext context, {required String source, String? replaced}) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/themes/edit'),
          fullscreenDialog: true,
          builder: (_) => ThemeEditorScreen(source: source, replaced: replaced),
        ),
      ),
    );
  }

  Future<void> _copy(BuildContext context, String source) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    await Clipboard.setData(ClipboardData(text: source.trim()));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.themesCopied)));
  }

  Future<void> _delete(BuildContext context, String source) async {
    final controller = AppControllerScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final wasUsed = controller.settings.themeSource == source;
    await controller.removeOwnTheme(source);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.themesDeleted),
          persist: false,
          action: SnackBarAction(
            label: l10n.commonUndo,
            onPressed: () => unawaited(
              controller.saveOwnTheme(
                source,
                use: wasUsed && controller.settings.themeSource.isEmpty,
              ),
            ),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppControllerScope.of(context);
    final settings = controller.settings;
    final l10n = AppLocalizations.of(context);
    final own = settings.ownThemes;
    final skins = ['', ...themeSkins];
    final languageCode = Localizations.localeOf(context).languageCode;

    Widget card(String source, {required bool isOwn}) => _ThemeCard(
      key: ValueKey('theme-$isOwn-${source.hashCode}'),
      source: source,
      name: themeNameOf(context, source),
      isUsed: settings.themeSource == source,
      onUse: () => unawaited(controller.useTheme(source)),
      actions: source.isEmpty
          ? const []
          : [
              (
                Icons.edit_outlined,
                isOwn ? l10n.themesEdit : l10n.themesEditCopy,
                () => _open(
                  context,
                  source: source,
                  replaced: isOwn ? source : null,
                ),
              ),
              (
                Icons.copy_rounded,
                l10n.themesCopyJson,
                () => unawaited(_copy(context, source)),
              ),
              if (isOwn)
                (
                  Icons.delete_outline_rounded,
                  l10n.commonDelete,
                  () => unawaited(_delete(context, source)),
                ),
            ],
    );

    return SettingsScaffold(
      appBar: AppBar(title: Text(l10n.themesTitle)),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final side = constraints.maxWidth > 900
              ? (constraints.maxWidth - 868) / 2
              : 16.0;
          final columns = ((constraints.maxWidth - side * 2) / 200)
              .floor()
              .clamp(2, 4);
          final nameHeight = MediaQuery.textScalerOf(context).scale(17) + 31;
          final width =
              (constraints.maxWidth - side * 2 - 14 * (columns - 1)) / columns;
          Widget grid(List<Widget> cards) => SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: side),
            sliver: SliverGrid.count(
              crossAxisCount: columns,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              childAspectRatio: width / (width * 1.12 + nameHeight),
              children: cards,
            ),
          );
          Widget title(String text) => SliverPadding(
            padding: EdgeInsets.fromLTRB(side, 18, side, 12),
            sliver: SliverToBoxAdapter(
              child: Text(
                text,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          );
          return CustomScrollView(
            slivers: [
              if (own.isNotEmpty) ...[
                title(l10n.themesOwn),
                grid([for (final source in own) card(source, isOwn: true)]),
                title(l10n.themesSkins),
              ] else
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
              grid([for (final source in skins) card(source, isOwn: false)]),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  side,
                  22,
                  side,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                sliver: SliverToBoxAdapter(
                  child: FilledButton.icon(
                    key: const ValueKey('create-theme'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(54),
                    ),
                    onPressed: () => _open(
                      context,
                      source: languageCode == 'zh'
                          ? themeStarter.replaceFirst('My theme', '我的主題')
                          : themeStarter,
                    ),
                    icon: const Icon(Icons.data_object_rounded),
                    label: Text(
                      l10n.themesCreate,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A look at the front page in [source] for [brightness].
class ThemePreview extends StatefulWidget {
  const ThemePreview({
    required this.source,
    required this.brightness,
    this.isLow = false,
    super.key,
  });

  final String source;
  final Brightness brightness;
  final bool isLow;

  @override
  State<ThemePreview> createState() => _ThemePreviewState();
}

class _ThemePreviewState extends State<ThemePreview> {
  Object? _madeFor;
  ThemeData? _theme;

  @override
  Widget build(BuildContext context) {
    final settings = AppControllerScope.of(context).settings;
    // Making the colours of a theme takes a while, so only when it changes.
    final wanted = (
      widget.source,
      widget.brightness,
      settings.colorSource,
      settings.seedColor,
      settings.useAmoledDark,
    );
    if (wanted != _madeFor) {
      _madeFor = wanted;
      _theme = buildAppTheme(
        widget.brightness,
        settings: settings.copyWith(
          themeSource: widget.source,
          pageBackgroundImagePaths: const {},
        ),
      );
    }
    return Theme(
      data: _theme!,
      child: RepaintBoundary(child: HomeLookPreview(isLow: widget.isLow)),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.source,
    required this.name,
    required this.isUsed,
    required this.onUse,
    required this.actions,
    super.key,
  });

  final String source;
  final String name;
  final bool isUsed;
  final VoidCallback onUse;
  final List<(IconData, String, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // Of the setting and not of the page, which a theme may turn around.
    final brightness = switch (AppControllerScope.of(
      context,
    ).settings.themeMode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Semantics(
            button: true,
            selected: isUsed,
            label: name,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedContainer(
                  duration: AppMotion.duration(context),
                  curve: AppMotion.curve,
                  padding: EdgeInsets.all(isUsed ? 5 : 1),
                  decoration: BoxDecoration(
                    color: isUsed ? null : colors.outlineVariant,
                    borderRadius: BorderRadius.circular(isUsed ? 22 : 18),
                    border: isUsed
                        ? Border.all(color: colors.primary, width: 3)
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(isUsed ? 14 : 17),
                    child: ThemePreview(source: source, brightness: brightness),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: onUse,
                  ),
                ),
                if (isUsed)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: Icon(
                            Icons.check_rounded,
                            size: 22,
                            color: colors.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              const SizedBox(width: 6),
              Expanded(
                child: ExcludeSemantics(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (actions.isNotEmpty)
                PopupMenuButton<VoidCallback>(
                  key: ValueKey('theme-menu-$name'),
                  icon: const Icon(Icons.more_horiz_rounded),
                  position: PopupMenuPosition.under,
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    for (final (icon, label, action) in actions)
                      PopupMenuItem(
                        value: action,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(icon),
                          title: Text(label),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
