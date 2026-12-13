import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/tra_reminder.dart';
import '../core/transit_repository.dart';
import '../l10n/app_localizations.dart';

/// This entry stays reachable even offline, so cancel never depends on the
/// current station selection, the visibility of past trains or a fresh feed.
class TraReminderButton extends StatefulWidget {
  const TraReminderButton({
    super.key,
    required this.trains,
    required this.origin,
    required this.destination,
    required this.date,
  });

  final List<TraOdTrain> trains;
  final String origin;
  final String destination;
  final DateTime date;

  @override
  State<TraReminderButton> createState() => _TraReminderButtonState();
}

class _TraReminderButtonState extends State<TraReminderButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('tra-reminder'),
    icon: const Icon(Icons.notifications_none_rounded),
    tooltip: AppLocalizations.of(context).traReminder,
    onPressed: _busy ? null : _open,
  );

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _confirm(String text, String action) async {
    final l10n = AppLocalizations.of(context);
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(l10n.traReminder),
            content: Text(text),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.commonClose),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    final l10n = AppLocalizations.of(context);
    try {
      final pending = await TraReminderService.pending();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (pending != null) {
        if (await _confirm(
          '${pending.body}\n\n${l10n.traReminderActive}',
          l10n.traReminderRemove,
        )) {
          await TraReminderService.cancel(pending.id);
          _message(l10n.traReminderRemoved);
        }
        return;
      }

      final selection = widget;
      bool stillSelected() =>
          mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          identical(selection.trains, widget.trains) &&
          selection.origin == widget.origin &&
          selection.destination == widget.destination &&
          selection.date == widget.date;
      final now = DateTime.now();
      final choices = selection.trains
          .map(
            (train) =>
                TraReminderPlan.fromTimetable(train, selection.date, now),
          )
          .nonNulls
          .toList();
      if (choices.isEmpty) {
        _message(l10n.traReminderEmpty);
        return;
      }
      String summary(TraReminderPlan plan) => l10n.traReminderTrip(
        plan.train.trainNo,
        selection.origin,
        selection.destination,
        TraReminderPlan.taipeiLabel(plan.arrivalUtc),
      );

      final plan = await showModalBottomSheet<TraReminderPlan>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (context) => SafeArea(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: choices.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(l10n.traReminderPick),
                );
              }
              final plan = choices[index - 1];
              return ListTile(
                title: Text(summary(plan)),
                subtitle: Text(
                  l10n.railDepartsAt(
                    TraReminderPlan.taipeiLabel(plan.departureUtc),
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(context, plan),
              );
            },
          ),
        ),
      );
      if (!mounted || plan == null) return;
      if (!stillSelected()) {
        _message(l10n.traReminderChanged);
        return;
      }
      final body = summary(plan);
      final when = l10n.traReminderAt(
        TraReminderPlan.taipeiLabel(plan.triggerUtc),
      );
      if (!await _confirm('$body\n\n$when', l10n.traReminderAdd)) return;
      await TraReminderService.schedule(
        plan: plan,
        title: l10n.traReminder,
        body: body,
        stillSelected: stillSelected,
      );
      _message(l10n.traReminderSet);
    } on PlatformException catch (e) {
      _message(switch (e.code) {
        'changed' => l10n.traReminderChanged,
        'denied' => l10n.routeDetailNotificationPermissionRequired,
        _ => l10n.traReminderUnavailable,
      });
    } on MissingPluginException {
      _message(l10n.traReminderUnavailable);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
