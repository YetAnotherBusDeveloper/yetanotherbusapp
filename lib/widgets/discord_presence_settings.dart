import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/discord_presence_status.dart';
import '../l10n/app_localizations.dart';

class DiscordPresenceSettings extends StatefulWidget {
  const DiscordPresenceSettings({super.key});

  @override
  State<DiscordPresenceSettings> createState() => _DiscordPresenceSettingsState();
}

class _DiscordPresenceSettingsState extends State<DiscordPresenceSettings> {
  AppLifecycleListener? _androidLifecycleListener;
  bool _androidAppAvailable = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        androidDiscordAppId.isNotEmpty) {
      // Discord may be installed or removed while YABus is in the background.
      _androidLifecycleListener = AppLifecycleListener(
        onResume: _checkAndroidApp,
      );
      _checkAndroidApp();
    }
  }

  @override
  void dispose() {
    _androidLifecycleListener?.dispose();
    super.dispose();
  }

  Future<void> _checkAndroidApp() async {
    final available = await isAndroidDiscordPresenceAvailable();
    if (mounted && available != _androidAppAvailable) {
      setState(() => _androidAppAvailable = available);
    }
  }

  @override
  Widget build(BuildContext context) {
    final platform = defaultTargetPlatform;
    final supported = switch (platform) {
      TargetPlatform.android => _androidAppAvailable,
      TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.windows =>
        true,
      _ => false,
    };
    if (kIsWeb || !supported) {
      return const SizedBox.shrink();
    }

    final controller = AppControllerScope.of(context);
    final settings = controller.settings;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final isAndroid = platform == TargetPlatform.android;
    final enabled = isAndroid
        ? settings.androidDiscordPresenceEnabled
        : settings.desktopDiscordPresenceEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),
        Text(
          l10n.databaseDiscordPresenceSection,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.databaseDiscordPresenceTitle),
          subtitle: Text(l10n.databaseDiscordPresenceDescription),
          value: enabled,
          onChanged: isAndroid
              ? controller.updateAndroidDiscordPresenceEnabled
              : controller.updateDesktopDiscordPresenceEnabled,
        ),
        if (isAndroid)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              l10n.androidDiscordPresenceDescription,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ValueListenableBuilder<String?>(
          valueListenable: discordPresenceError,
          builder: (context, error, _) => error == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    error,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilterChip(
              label: Text(l10n.databasePresenceCurrentPage),
              selected: settings.desktopDiscordShowScreen,
              onSelected: enabled
                  ? controller.updateDesktopDiscordShowScreen
                  : null,
            ),
            FilterChip(
              label: Text(l10n.databasePresenceRegion),
              selected: settings.desktopDiscordShowProvider,
              onSelected: enabled
                  ? controller.updateDesktopDiscordShowProvider
                  : null,
            ),
            FilterChip(
              label: Text(l10n.databasePresenceRouteName),
              selected: settings.desktopDiscordShowRouteName,
              onSelected: enabled
                  ? controller.updateDesktopDiscordShowRouteName
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}
