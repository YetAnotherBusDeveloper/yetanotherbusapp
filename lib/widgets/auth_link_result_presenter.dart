import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/auth_service.dart';
import '../core/auth_token_store.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localized_labels.dart';

/// Display name of a sign-in provider as the server reports it.
String authProviderLabel(String provider) {
  return switch (provider.trim().toLowerCase()) {
    'discord' => 'Discord',
    'google' => 'Google',
    'apple' => 'Apple',
    _ => provider.trim().isEmpty ? 'OAuth' : provider.trim(),
  };
}

/// Tells the user how linking a sign-in provider went, and asks before
/// merging when the provider already belongs to another account.
Future<void> presentAuthLinkResult(
  BuildContext context,
  AppController controller,
  AuthLinkCallbackResult result, {
  ScaffoldMessengerState? messenger,
}) async {
  final l10n = AppLocalizations.of(context);
  final effectiveMessenger = messenger ?? ScaffoldMessenger.maybeOf(context);
  switch (result.outcome) {
    case AuthLinkOutcome.linked:
      effectiveMessenger?.showSnackBar(
        SnackBar(
          content: Text(
            l10n.shellAccountLinked(authProviderLabel(result.provider)),
          ),
        ),
      );
    case AuthLinkOutcome.alreadyLinked:
      effectiveMessenger?.showSnackBar(
        SnackBar(
          content: Text(
            l10n.shellAccountAlreadyLinked(authProviderLabel(result.provider)),
          ),
        ),
      );
    case AuthLinkOutcome.mergeRequired:
      await _showAccountMergeDialog(context, controller, result);
  }
}

Future<void> _showAccountMergeDialog(
  BuildContext context,
  AppController controller,
  AuthLinkCallbackResult result,
) async {
  final preview = result.mergePreview;
  if (!context.mounted || preview == null) {
    return;
  }
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.shellMergeAccountsTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.shellMergeAccountsDescription(
                authProviderLabel(result.provider),
              ),
            ),
            const SizedBox(height: 12),
            for (final identity in preview.sourceIdentities)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  child: Icon(Icons.link_rounded, size: 18),
                ),
                title: Text(
                  identity.displayName.trim().isEmpty
                      ? authProviderLabel(identity.provider)
                      : identity.displayName,
                ),
                subtitle: Text(
                  identity.email.trim().isEmpty
                      ? authProviderLabel(identity.provider)
                      : identity.email,
                ),
              ),
            if (preview.activeDeviceCount > 0) ...[
              const SizedBox(height: 8),
              Text(l10n.shellActiveDevices(preview.activeDeviceCount)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.shellMergeAccountsAction),
        ),
      ],
    ),
  );
  if (!context.mounted || confirmed != true) {
    return;
  }
  try {
    await controller.confirmPendingAccountMerge(preview.mergeToken);
    if (!context.mounted) {
      return;
    }
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          l10n.shellAccountsMerged(authProviderLabel(result.provider)),
        ),
      ),
    );
  } on AuthTokenExpiredException {
    if (!context.mounted) return;
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.accountLinkSignInAgain)),
    );
  } catch (error) {
    if (!context.mounted) {
      return;
    }
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          l10n.shellMergeFailed(localizedFriendlyError(l10n, error)),
        ),
      ),
    );
  }
}
