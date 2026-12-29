import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../core/announcement_push_service.dart';
import '../core/auth_service.dart';
import '../core/auth_token_store.dart';
import '../core/push_registration.dart';
import '../core/remote_trip_service.dart';
import '../l10n/app_localizations.dart';

/// These switches only affect remote alerts on this installation. Neither
/// one changes the local trip monitor, notification permission or Live Activity.
class DevicePushSettings extends StatefulWidget {
  const DevicePushSettings({super.key});

  @override
  State<DevicePushSettings> createState() => _DevicePushSettingsState();
}

class _DevicePushSettingsState extends State<DevicePushSettings> {
  final _push = AnnouncementPushService.instance;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _push.registration.loadPreferences().catchError((Object error) {
      _push.registration.unavailable();
      throw error;
    }).ignore();
  }

  Future<void> _sync({bool? news, bool? account}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final locale = Localizations.localeOf(context);
    try {
      if (news == null && account == null) {
        if (_push.registration.status == PushStatus.denied && !kIsWeb) {
          await Geolocator.openAppSettings();
        } else {
          await _push.retry(locale: locale, ask: true);
        }
      } else {
        await _push.registration.update(announcements: news, account: account);
        if (_push.registration.status == PushStatus.unavailable &&
            (news == true || account == true)) {
          await _push.retry(locale: locale, ask: true);
        }
      }
    } catch (_) {
      _push.registration.unavailable();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final registration = _push.registration;
    return ListenableBuilder(
      listenable: registration,
      builder: (context, _) {
        final status = switch (registration.status) {
          PushStatus.registered => l10n.pushRegistered,
          PushStatus.denied => l10n.pushDenied,
          PushStatus.waitingForApple => l10n.pushWaitingForApple,
          PushStatus.retrying => l10n.pushRetrying,
          PushStatus.disabled => l10n.pushDisabled,
          PushStatus.unavailable => l10n.pushUnavailable,
          PushStatus.starting => l10n.pushNotRegistered,
        };
        return Column(
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.pushAnnouncements),
              subtitle: Text(l10n.pushLocalOnly),
              value: registration.announcements,
              onChanged: _busy ? null : (value) => _sync(news: value),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.pushAccount),
              subtitle: Text(
                kIsWeb ? l10n.pushAccountWeb : l10n.pushAccountDetail,
              ),
              value: registration.account,
              onChanged: _busy ? null : (value) => _sync(account: value),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.notifications_outlined),
              title: Text(
                status,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              trailing: _busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : IconButton(
                      tooltip:
                          registration.status == PushStatus.denied && !kIsWeb
                          ? l10n.pushSystemSettings
                          : l10n.commonRefresh,
                      icon: Icon(
                        registration.status == PushStatus.denied && !kIsWeb
                            ? Icons.settings_outlined
                            : Icons.refresh,
                      ),
                      onPressed: () => _sync(),
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Read on demand. Discord does the selection, using this same server list.
class DiscordDevicesCard extends StatefulWidget {
  const DiscordDevicesCard({super.key, required this.session});
  final AuthSession session;

  @override
  State<DiscordDevicesCard> createState() => _DiscordDevicesCardState();
}

class _DiscordDevicesCardState extends State<DiscordDevicesCard> {
  final _service = RemoteTripService.instance;
  Future<({List<Map> devices, List<Map> links})>? _data;
  bool _busy = false;

  void _refresh() => setState(() => _data = _service.integrationDevices());

  Future<void> _unlink(String id) async {
    final login = widget.session.token;
    final l10n = AppLocalizations.of(context);
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.pushUnlink),
        content: Text(l10n.pushUnlinkConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.pushUnlink),
          ),
        ],
      ),
    );
    if (remove != true || !mounted || _busy || login != AuthTokenStore.token) {
      return;
    }
    setState(() => _busy = true);
    final ok = await _service.unlinkDiscord(linkId: id, login: login);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.pushManageError)));
    }
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.devices_rounded),
        title: Text(l10n.pushDiscordDevices),
        onExpansionChanged: (expanded) {
          if (expanded) _refresh();
        },
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          Text(l10n.pushLinkGuide),
          FutureBuilder(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: LinearProgressIndicator(),
                );
              }
              final result = snapshot.data;
              if (result == null ||
                  widget.session.token != AuthTokenStore.token) {
                return Text(l10n.pushManageError);
              }
              return Column(
                children: [
                  if (result.links.isEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l10n.pushNotLinked),
                    ),
                  for (final link in result.links)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${link['external_name'] ?? 'Discord'}'),
                      subtitle: Text(
                        link['active'] == false
                            ? l10n.pushNotLinked
                            : l10n.pushLinked,
                      ),
                      trailing: IconButton(
                        tooltip: l10n.pushUnlink,
                        icon: const Icon(Icons.link_off),
                        onPressed: _busy
                            ? null
                            : () => _unlink('${link['link_id']}'),
                      ),
                    ),
                  const Divider(),
                  for (final device in result.devices)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        [
                          '${device['device_name'] ?? 'YABus'}',
                          if (device['device_id'] == widget.session.deviceId)
                            l10n.pushThisDevice,
                        ].join(' · '),
                      ),
                      subtitle: Text(
                        [
                          if (device['push_platform'] != null)
                            device['push_platform'] == 'ios'
                                ? 'iOS'
                                : '${device['push_platform']}',
                          if (device['can_receive_reminders'] == true)
                            l10n.pushArrival,
                          if (device['can_start_trip'] == true)
                            device['push_platform'] == null
                                ? l10n.pushForegroundOnly
                                : l10n.pushTrip,
                          if (device['can_receive_reminders'] != true &&
                              device['can_start_trip'] != true)
                            l10n.pushNoDeviceAlerts,
                        ].join(' · '),
                      ),
                    ),
                ],
              );
            },
          ),
          TextButton.icon(
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
            label: Text(l10n.commonRefresh),
          ),
        ],
      ),
    );
  }
}
