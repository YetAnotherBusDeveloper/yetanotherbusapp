import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_build_info.dart';
import '../core/app_controller.dart';
import '../core/app_update_service.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';

Future<void> showAppUpdateDialog(
  BuildContext context, {
  required AppController controller,
  required AppUpdateCheckResult result,
}) async {
  final update = result.update;
  if (!result.hasUpdate ||
      update == null ||
      (update.packageFormat == AppUpdatePackageFormat.ipa &&
          update.lcSignImportUri == null)) {
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return _AppUpdateDialog(controller: controller, update: update);
    },
  );
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({required this.controller, required this.update});

  final AppController controller;
  final AppUpdateInfo update;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

enum _IpaAction { lcSign, download, copy }

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _installing = false;
  double? _progress;
  String _statusMessage = '';

  Future<void> _openIpa(_IpaAction action) async {
    if (_installing || widget.update.lcSignImportUri == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _installing = true;
      _statusMessage = l10n.appUpdateChecking;
    });

    // A rolling release can change while this dialog is open. Don't silently
    // import a different build, or open a link after the user has dismissed it.
    var message = l10n.appUpdateIpaUnavailable;
    try {
      final result = await widget.controller.appUpdateService.checkForUpdates(
        AppUpdateChannel.nightly,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final fresh = result.update;
      final importUri = fresh?.lcSignImportUri;
      if (!result.hasUpdate ||
          fresh == null ||
          importUri == null ||
          fresh.downloadUrl != widget.update.downloadUrl) {
        return;
      }

      if (action == _IpaAction.copy) {
        await _copyLink(fresh.downloadUrl);
        message = '';
        return;
      }
      final openLcSign = action == _IpaAction.lcSign;
      message = openLcSign ? l10n.appUpdateLcSignFailed : l10n.linkOpenFailed;
      final opened = await launchUrl(
        openLcSign ? importUri : Uri.parse(fresh.downloadUrl),
        mode: LaunchMode.externalApplication,
      );
      if (opened) message = '';
    } on PlatformException {
      // Keep both manual options available when iOS cannot launch LCSign.
    } on MissingPluginException {
      // No external URL handler is registered.
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
          _statusMessage = message;
        });
      }
    }
  }

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).appUpdateDownloadLinkCopied),
      ),
    );
  }

  Future<void> _openMarkdownLink(String? href) async {
    if (href == null) {
      return;
    }

    final uri = Uri.tryParse(href);
    if (uri == null ||
        (widget.update.packageFormat == AppUpdatePackageFormat.ipa &&
            (uri.scheme != 'https' ||
                uri.host != 'github.com' ||
                !uri.path.startsWith(
                  '/YetAnotherBusDeveloper/yetanotherbusapp/',
                )))) {
      return;
    }

    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!mounted || opened) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).linkOpenFailed)),
    );
  }

  String? _buildChangelogMarkdown(AppLocalizations l10n) {
    final notes = widget.update.notes?.trim();
    final detailsUrl = widget.update.detailsUrl?.trim();
    final sections = <String>[];

    if (widget.update.channel == AppUpdateChannel.nightly) {
      sections.add(_buildNightlyCommitMarkdown(l10n));
    }

    if (detailsUrl != null && detailsUrl.isNotEmpty) {
      final rangeLabel =
          '${widget.update.currentDisplayLabel}...${widget.update.latestDisplayLabel}';
      sections.add(l10n.appUpdateFullChangesMarkdown(rangeLabel, detailsUrl));
    }

    if (notes != null && notes.isNotEmpty) {
      sections.add(notes);
    }

    if (sections.isEmpty) {
      return null;
    }
    return sections.join('\n\n');
  }

  String _buildNightlyCommitMarkdown(AppLocalizations l10n) {
    final commitHash = widget.update.latestVersionLabel;
    final commitUrl = Uri.https(
      'github.com',
      '/${AppBuildInfo.repoOwner}/${AppBuildInfo.repoName}/commit/$commitHash',
    );
    return l10n.appUpdateCommitMarkdown(
      widget.update.latestDisplayLabel,
      commitUrl.toString(),
    );
  }

  String _localizedUpdateTitle(AppLocalizations l10n) {
    return switch (widget.update.channel) {
      AppUpdateChannel.nightly => l10n.appUpdateNightlyDialogTitle,
      AppUpdateChannel.release => l10n.appUpdateReleaseDialogTitle(
        widget.update.latestDisplayLabel,
      ),
      AppUpdateChannel.developer => l10n.appUpdatesTitle,
    };
  }

  String _localizedInstallerMessage(AppLocalizations l10n, String message) {
    const failurePrefix = '下載或安裝更新失敗：';
    if (message.startsWith(failurePrefix)) {
      return l10n.appUpdateInstallFailed(
        message.substring(failurePrefix.length),
      );
    }

    return switch (message) {
      '下載更新中…' => l10n.appUpdateDownloading,
      '整理安裝檔中…' => l10n.appUpdatePreparingInstaller,
      '啓動安裝程式…' => l10n.appUpdateLaunchingInstaller,
      '準備關閉 App 並啓動安裝程式…' => l10n.appUpdatePreparingDesktopInstaller,
      '這個平台不支援 app 內安裝更新。' => l10n.appUpdateInstallUnsupported,
      '請先允許這個 app 安裝未知應用程式，再重新點一次更新。' =>
        l10n.appUpdateInstallPermissionRequired,
      '安裝程式已啓動。' => l10n.appUpdateInstallerLaunched,
      '即將關閉 App 並啓動安裝程式。' => l10n.appUpdateDesktopInstallerScheduled,
      _ => message,
    };
  }

  Future<void> _installUpdate() async {
    if (_installing) {
      return;
    }

    final l10n = AppLocalizations.of(context);
    setState(() {
      _installing = true;
      _progress = 0;
      _statusMessage = l10n.appUpdatePreparing;
    });

    final messenger = ScaffoldMessenger.of(context);
    final installResult = await widget.controller.installAppUpdate(
      widget.update,
      onProgress: (progress, message) {
        if (!mounted) {
          return;
        }
        setState(() {
          _progress = progress;
          _statusMessage = _localizedInstallerMessage(l10n, message);
        });
      },
    );

    if (!mounted) {
      return;
    }

    if (installResult.didLaunchInstaller &&
        _shouldExitAfterSchedulingInstaller) {
      Navigator.of(context).pop();
      await widget.controller.appUpdateInstaller.exitAfterLaunchingInstaller();
      await SystemNavigator.pop();
      return;
    }

    setState(() {
      _installing = false;
      _progress = null;
      _statusMessage = '';
    });

    messenger.showSnackBar(
      SnackBar(
        content: Text(_localizedInstallerMessage(l10n, installResult.message)),
      ),
    );

    if (installResult.didLaunchInstaller) {
      Navigator.of(context).pop();
    }
  }

  bool get _shouldExitAfterSchedulingInstaller =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isIpa = widget.update.lcSignImportUri != null;
    final canInstallInApp =
        !isIpa && widget.controller.appUpdateInstaller.supportsInAppInstall;
    final changelogMarkdown = _buildChangelogMarkdown(l10n);

    return AlertDialog(
      title: Text(_localizedUpdateTitle(l10n)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.update.channel == AppUpdateChannel.nightly)
                Text(
                  l10n.appUpdateNightlySummary(
                    widget.update.latestDisplayLabel,
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                l10n.appUpdateCurrentVersion(widget.update.currentDisplayLabel),
              ),
              Text(
                l10n.appUpdateLatestVersion(widget.update.latestDisplayLabel),
              ),
              if (isIpa) ...[
                const SizedBox(height: 12),
                Text(l10n.appUpdateIpaInstructions),
                Wrap(
                  children: [
                    TextButton.icon(
                      onPressed: _installing
                          ? null
                          : () => _openIpa(_IpaAction.download),
                      icon: const Icon(Icons.download_outlined),
                      label: Text(l10n.appUpdateDownloadIpa),
                    ),
                    IconButton(
                      tooltip: l10n.appUpdateCopyDownloadLink,
                      onPressed: _installing
                          ? null
                          : () => _openIpa(_IpaAction.copy),
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ],
                ),
                if (!_installing && _statusMessage.isNotEmpty)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _statusMessage,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
              if (_installing) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 8),
                Text(_statusMessage),
              ],
              if (changelogMarkdown != null) ...[
                const SizedBox(height: 16),
                Text(
                  l10n.appUpdateContentsTitle,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                MarkdownBody(
                  data: changelogMarkdown,
                  onTapLink: (text, href, title) => _openMarkdownLink(href),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!isIpa)
          TextButton(
            onPressed: _installing
                ? null
                : () => _copyLink(widget.update.downloadUrl),
            child: Text(
              canInstallInApp
                  ? l10n.appUpdateCopyDownloadLink
                  : l10n.appUpdateDownloadLink,
            ),
          ),
        TextButton(
          onPressed: _installing && !isIpa
              ? null
              : () => Navigator.of(context).pop(),
          child: Text(canInstallInApp ? l10n.commonLater : l10n.commonClose),
        ),
        if (isIpa)
          FilledButton(
            onPressed: _installing ? null : () => _openIpa(_IpaAction.lcSign),
            child: Text(l10n.appUpdateLcSignImport),
          ),
        if (canInstallInApp)
          FilledButton(
            onPressed: _installing ? null : _installUpdate,
            child: Text(l10n.appUpdateDownloadAndInstall),
          ),
      ],
    );
  }
}
