import 'package:flutter/material.dart';

import '../app/bus_app.dart';
import '../core/app_motion.dart';
import '../core/christmas_theme.dart';
import '../l10n/app_localizations.dart';
import 'christmas_decorations.dart';

/// Asks once each December whether to put the Christmas theme on. Folds away
/// as soon as it has an answer, and takes no room the rest of the year.
class ChristmasThemePrompt extends StatefulWidget {
  const ChristmasThemePrompt({this.padding = EdgeInsets.zero, super.key});

  /// Room around the card, given up together with it.
  final EdgeInsetsGeometry padding;

  @override
  State<ChristmasThemePrompt> createState() => _ChristmasThemePromptState();
}

class _ChristmasThemePromptState extends State<ChristmasThemePrompt> {
  bool _answering = false;

  Future<void> _answer(bool accepted) async {
    if (_answering) return;
    final controller = AppControllerScope.read(context);
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _answering = true);
    try {
      await controller.updateChristmasThemeEnabled(accepted, fromPrompt: true);
    } finally {
      if (mounted) setState(() => _answering = false);
    }
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          accepted
              ? l10n.christmasThemeEnabledMessage
              : l10n.christmasThemeDeclinedMessage,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final offered = AppControllerScope.of(context).shouldOfferChristmasTheme;
    return AnimatedSize(
      duration: AppMotion.duration(context),
      curve: AppMotion.curve,
      alignment: Alignment.topCenter,
      child: offered
          ? Padding(padding: widget.padding, child: _buildCard(context))
          : const SizedBox(width: double.infinity),
    );
  }

  Widget _buildCard(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = ChristmasTheme.promptScheme;
    final answer = _answering ? null : _answer;

    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Theme(
          data: theme.copyWith(colorScheme: scheme),
          child: Card(
            clipBehavior: Clip.antiAlias,
            color: scheme.primaryContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(color: scheme.primary.withValues(alpha: .3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ChristmasLights(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ChristmasTheme.isChristmasDay(seasonalClock())
                            ? l10n.christmasPromptTitleChristmasDay
                            : l10n.christmasPromptTitle,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.christmasPromptBody,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: OverflowBar(
                          spacing: 8,
                          overflowSpacing: 4,
                          alignment: MainAxisAlignment.end,
                          overflowAlignment: OverflowBarAlignment.end,
                          children: [
                            TextButton(
                              onPressed: answer == null
                                  ? null
                                  : () => answer(false),
                              child: Text(l10n.christmasPromptDecline),
                            ),
                            FilledButton(
                              onPressed: answer == null
                                  ? null
                                  : () => answer(true),
                              child: Text(l10n.christmasPromptAccept),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
