import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'pack.dart';
import 'pack_library.dart';

String validationMessage(AppLocalizations l10n, PackFormatException error) {
  final reason = switch (error.issue) {
    PackIssue.syntax => l10n.packSyntax,
    PackIssue.unsupportedSchema => l10n.packSchema,
    PackIssue.unknownField => l10n.packUnknownField,
    PackIssue.invalidValue => l10n.packInvalid,
    PackIssue.limit => l10n.packLimit,
    PackIssue.duplicate => l10n.packDuplicate,
    PackIssue.reference => l10n.packReference,
    PackIssue.unreachable => l10n.packUnreachable,
  };
  final location = error.line == null
      ? error.path
      : l10n.packErrorLine(error.line!);
  return '$location · $reason${error.hint == null ? '' : ' ${l10n.packSuggestion(error.hint!)}'}';
}

void packNotice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

void packFailure(BuildContext context, Object error) {
  final l10n = AppLocalizations.of(context);
  packNotice(context, switch (error) {
    PackLibraryError.full => l10n.packCapacity,
    PackLibraryError.stale => l10n.packStale,
    PackLibraryError.version => l10n.packConflict,
    PackFormatException() => validationMessage(l10n, error),
    _ => l10n.packStorageError,
  });
}
