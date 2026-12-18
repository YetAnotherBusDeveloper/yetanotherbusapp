import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';

void showAutoFavoritedSnackBar(
  BuildContext context,
  AppController controller,
  FavoriteStop favorite,
) {
  final l10n = AppLocalizations.of(context);
  final label = favorite.stopName?.trim().isNotEmpty == true
      ? favorite.stopName!.trim()
      : favorite.routeName?.trim().isNotEmpty == true
      ? favorite.routeName!.trim()
      : l10n.autoFavoriteFallback;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(l10n.autoFavoriteAdded(label)),
      persist: MediaQuery.accessibleNavigationOf(context),
      action: SnackBarAction(
        label: l10n.commonUndo,
        onPressed: () => unawaited(
          controller.removeFavoriteStop(
            AppController.autoFavoriteGroupName,
            favorite,
          ),
        ),
      ),
    ),
  );
}
