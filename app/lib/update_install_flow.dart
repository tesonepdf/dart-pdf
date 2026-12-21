import 'package:dart_pdf_editor/dart_pdf_editor.dart' show showPdfDialog;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_info.dart';
import 'app_log.dart';
import 'l10n/app_l10n.dart';
import 'l10n/app_localizations.dart';
import 'patch_manifest.dart' show PatchStepInfo;
import 'patch_update_stub.dart' if (dart.library.io) 'patch_update_io.dart';
import 'update.dart';
import 'update_handoff.dart';
import 'update_installer.dart';
import 'update_keep_alive.dart';
import 'update_platform.dart';
import 'windows_update_stub.dart'
    if (dart.library.io) 'windows_update_io.dart';

/// Runs the interactive "update now" flow for the update [updates] found: on
/// desktop, downloads the artifact in a progress dialog and applies it in place
/// (AppImage self-replace + relaunch) or hands it to the OS installer
/// (macOS/Windows). Where no in-app apply path exists, or on failure, it falls
/// back to opening the browser download.
///
/// Reused by both the Settings "Update now" button and the startup banner.
Future<void> startUpdateInstall(
  BuildContext context, {
  required UpdateService updates,
  required UpdateInstaller installer,
}) async {
  final url = updates.downloadUrl;
  if (url == null) return;
  final assetName = updates.downloadAssetName;

  // Capture the messenger and localizations before any await, so a snackbar
  // still resolves after the async download even if the context is unmounted.
  final messenger = ScaffoldMessenger.of(context);
  final l10n = appL10n(context);

  // No in-app apply path (mobile, a release page only, a Linux tarball): keep
  // the old behaviour and open the download in the browser.
  final mode = installer.modeFor(assetName);
  if (mode == UpdateApplyMode.unsupported) {
    await _openInBrowser(messenger, l10n, url);
    return;
  }

  // Windows: only the changed files are downloaded and swapped in.
  if (mode == UpdateApplyMode.patchFiles) {
    await _startWindowsFilesUpdate(
      context,
      updates: updates,
      messenger: messenger,
      l10n: l10n,
      fallbackUrl: updates.windowsZipUrl ?? url,
    );
    return;
  }

  final progress =
      ValueNotifier<_UpdateProgress>(const _UpdateProgress(fraction: null));
  var cancelled = false;

  final dialogFuture = showPdfDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _UpdateProgressDialog(
      progress: progress,
      onCancel: () => cancelled = true,
      headline: 'Aggiorno da ${AppInfo.displayVersion} '
          'a ${updates.latest?.displayVersion ?? "?"}',
    ),
  );

  void notifyProgress() => UpdateKeepAlive.progress(progress.value.fraction);
  progress.addListener(notifyProgress);
  UpdateKeepAlive.start();

  UpdateInstallOutcome? outcome;
  Object? failure;
  AppLog.instance.info(
      'Aggiornamenti',
      'Inizio aggiornamento: da ${AppInfo.displayVersion} '
      'a ${updates.latest?.displayVersion ?? "?"}');
  try {
    // Android: prima la strada leggera (solo le patch); se non c'e' o qualcosa
    // non torna, si scarica l'APK completo come sempre.
    // Se l'aggiornamento completo e' gia' sul telefono (scaricato da solo in
    // background) si installa subito, senza patch e senza riscaricare.
    final version = updates.latest?.identity;
    final alreadyDownloaded = await installer.isDownloaded(
      assetName: assetName!,
      expectedSize: updates.downloadAssetSize,
      version: version,
      fullIsCurrent: updates.latest?.fullApkIsCurrent ?? true,
    );
    final patched = alreadyDownloaded
        ? _PatchStep.plainDownload
        : await _tryPatched(
            updates: updates,
            installer: installer,
            progress: progress,
            isCancelled: () => cancelled,
          );
    AppLog.instance.info(
        'Aggiornamenti',
        'Aggiornamento ${updates.latest?.displayVersion ?? "?"}: '
            'tipo ${updates.latest?.updateKind ?? "?"}, '
            'APK completo gia\' sul telefono: $alreadyDownloaded, '
            'patch: ${patched.name}');
    if (!(updates.latest?.fullApkIsCurrent ?? true) &&
        patched != _PatchStep.handedOff) {
      AppLog.instance.info(
          'Aggiornamenti',
          'La patch non e\' partita: si prova l\'APK completo della release, '
              'che e\' la base delle patch (una build piu\' vecchia)');
    }
    if (patched == _PatchStep.handedOff) {
      outcome = UpdateInstallOutcome.handedOff;
    } else {
      outcome = await installer.downloadAndApply(
        url: url,
        assetName: assetName,
        expectedSize: updates.downloadAssetSize,
        version: version,
        isCancelled: () => cancelled,
        onProgress: (received, total) {
          progress.value = _UpdateProgress(
              fraction: (total != null && total > 0) ? received / total : null,
              detail: "scarico l'aggiornamento completo");
        },
        // The AppImage path relaunches immediately after applying; show a
        // "restarting" state so the dialog isn't frozen at 100% before exit.
        onApplying: mode == UpdateApplyMode.inPlaceRelaunch
            ? () => progress.value = const _UpdateProgress(applying: true)
            : null,
      );
    }
  } on UpdateCancelledException {
    // User cancelled - close the dialog quietly, no toast.
    AppLog.instance.info('Aggiornamenti', 'Aggiornamento annullato dall\'utente');
  } catch (e) {
    failure = e;
  } finally {
    UpdateKeepAlive.stop();
  }

  // Dismiss the progress dialog. (An AppImage relaunch already exited the
  // process, so this only runs on hand-off, cancel, or failure.)
  if (context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
  }
  await dialogFuture;
  progress.dispose();

  if (failure != null) {
    final message =
        failure is UpdateInstallException ? failure.message : '$failure';
    AppLog.instance.error('Aggiornamenti', 'Aggiornamento non riuscito: $message');
    messenger.showSnackBar(SnackBar(
      key: const ValueKey('update-install-failed'),
      content: Text(l10n.updateFailed(message)),
      action: SnackBarAction(
        label: l10n.editorDownload,
        onPressed: () =>
            launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      ),
    ));
    return;
  }

  if (outcome == UpdateInstallOutcome.handedOff) {
    AppLog.instance.ok('Aggiornamenti',
        'Aggiornamento scaricato e passato all\'installazione di Android');
    // Android non dice se l'installazione e' riuscita: si annota la build
    // consegnata e, al ritorno dell'app, si guarda se la versione e' cambiata.
    final target = int.tryParse(updates.latest?.buildNumber ?? '');
    if (target != null) await UpdateHandoff.record(targetBuild: target);
    messenger.showSnackBar(SnackBar(
      key: const ValueKey('update-handed-off'),
      content: Text(l10n.updateHandedOff),
    ));
  }
}

/// Windows: scarica solo i file cambiati e li sostituisce da solo (l'app si
/// chiude e si riapre). Se non riesce, propone lo zip completo nel browser.
Future<void> _startWindowsFilesUpdate(
  BuildContext context, {
  required UpdateService updates,
  required ScaffoldMessengerState messenger,
  required AppLocalizations l10n,
  required String fallbackUrl,
}) async {
  final progress =
      ValueNotifier<_UpdateProgress>(const _UpdateProgress(fraction: null));
  var cancelled = false;
  final from = AppInfo.displayVersion;
  final to = updates.latest?.displayVersion ?? '?';

  final dialogFuture = showPdfDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _UpdateProgressDialog(
      progress: progress,
      onCancel: () => cancelled = true,
      headline: 'Aggiorno da $from a $to',
    ),
  );

  Object? failure;
  var nothingToChange = false;
  AppLog.instance
      .info('Aggiornamenti', 'Inizio aggiornamento Windows a file: da $from a $to');
  try {
    await applyWindowsFilesUpdate(
      assets: updates.latest?.assets ?? const <String, String>{},
      assetSizes: updates.latest?.assetSizes ?? const <String, int>{},
      isCancelled: () => cancelled,
      onProgress: (fraction, detail) {
        progress.value = _UpdateProgress(fraction: fraction, detail: detail);
      },
    );
    // Se il processo e' ancora qui, non c'era niente da sostituire.
    nothingToChange = true;
  } on UpdateCancelledException {
    AppLog.instance.info('Aggiornamenti', 'Aggiornamento annullato dall\'utente');
  } catch (e) {
    failure = e;
  }

  if (context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
  }
  await dialogFuture;
  progress.dispose();

  if (failure != null) {
    final message =
        failure is UpdateInstallException ? failure.message : '$failure';
    AppLog.instance.error('Aggiornamenti', 'Aggiornamento non riuscito: $message');
    messenger.showSnackBar(SnackBar(
      key: const ValueKey('update-install-failed'),
      content: Text(l10n.updateFailed(message)),
      action: SnackBarAction(
        label: l10n.editorDownload,
        onPressed: () =>
            launchUrl(Uri.parse(fallbackUrl), mode: LaunchMode.externalApplication),
      ),
    ));
    return;
  }
  if (nothingToChange) {
    messenger.showSnackBar(const SnackBar(
      content: Text('I file dell\'app sono già aggiornati'),
    ));
  }
}

enum _PatchStep {
  /// Non si usano le patch (altra piattaforma, nessun elenco): download normale.
  plainDownload,

  /// L'APK nuovo e' pronto e passato all'installazione di Android.
  handedOff,
}

/// Android: ricostruisce l'APK nuovo con le patch (solo la differenza) e lo
/// passa all'installazione. Se non riesce, il download completo e' permesso
/// solo quando l'APK della release e' la build corrente: nelle release con sole
/// patch quello e' la base, piu' vecchia, e Android lo rifiuterebbe come
/// downgrade, quindi in quel caso si lancia un errore.
Future<_PatchStep> _tryPatched({
  required UpdateService updates,
  required UpdateInstaller installer,
  required ValueNotifier<_UpdateProgress> progress,
  required bool Function() isCancelled,
  bool forceFull = false,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return _PatchStep.plainDownload;
  }
  if (installer.modeFor(updates.downloadAssetName) !=
      UpdateApplyMode.openArtifact) {
    return _PatchStep.plainDownload;
  }
  final assets = updates.latest?.assets;
  final installed = int.tryParse(updates.currentBuildNumber);
  if (assets == null || installed == null) return _PatchStep.plainDownload;
  final result = await buildPatchedApk(
    assets: assets,
    installedBuild: installed,
    forceFull: forceFull,
    isCancelled: isCancelled,
    onProgress: (f) {
      final v = progress.value;
      progress.value = _UpdateProgress(
          fraction: f, detail: v.detail, steps: v.steps, done: v.done);
    },
    onLog: (m) => progress.value = progress.value.copyWith(detail: m),
    onPlan: (steps) =>
        progress.value = progress.value.copyWith(steps: steps, done: 0),
    onStepDone: (i) =>
        progress.value = progress.value.copyWith(done: i + 1),
  );
  final apk = result.apkPath;
  if (apk != null) {
    await installer.handOffFile(apk);
    return _PatchStep.handedOff;
  }
  if (result.plainApkIsCurrent) return _PatchStep.plainDownload;
  throw const UpdateInstallException(
      'The update could not be rebuilt from the patches, and the full APK in '
      'the release is not the latest build. Try again later, or use '
      '"Reinstall everything" in Settings.');
}

/// "Reinstalla tutto" (ripristino): riparte dall'APK base della release e
/// applica tutte le patch fino all'ultima build, senza guardare cosa c'e' sul
/// telefono. Serve dopo una cancellazione dei dati o se qualcosa non va.
Future<void> startReinstallAll(
  BuildContext context, {
  required UpdateService updates,
  required UpdateInstaller installer,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final italian = Localizations.localeOf(context).languageCode == 'it';
  String t(String it, String en) => italian ? it : en;

  await updates.checkForUpdates(force: true);
  if (!context.mounted) return;

  final progress =
      ValueNotifier<_UpdateProgress>(const _UpdateProgress(fraction: null));
  var cancelled = false;
  final dialogFuture = showPdfDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _UpdateProgressDialog(
      progress: progress,
      onCancel: () => cancelled = true,
      headline: 'Aggiorno da ${AppInfo.displayVersion} '
          'a ${updates.latest?.displayVersion ?? "?"}',
    ),
  );

  var done = false;
  Object? failure;
  try {
    done = await _tryPatched(
          updates: updates,
          installer: installer,
          progress: progress,
          isCancelled: () => cancelled,
          forceFull: true,
        ) ==
        _PatchStep.handedOff;
  } on UpdateCancelledException {
    // annullato: niente avviso
  } catch (e) {
    failure = e;
  }

  if (context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
  }
  await dialogFuture;
  progress.dispose();

  if (done || cancelled) return;
  final reason = failure is UpdateInstallException
      ? failure.message
      : (failure?.toString() ??
          t('elenco delle patch non disponibile', 'patch list not available'));
  messenger.showSnackBar(SnackBar(
    key: const ValueKey('reinstall-all-failed'),
    content: Text(t('Reinstallazione non riuscita: $reason',
        'Reinstall failed: $reason')),
  ));
}

Future<void> _openInBrowser(
  ScaffoldMessengerState messenger,
  AppLocalizations l10n,
  String url,
) async {
  final opened =
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!opened) {
    messenger.showSnackBar(SnackBar(
      content: Text(l10n.settingsCouldNotOpenDownload),
    ));
  }
}

/// The progress dialog's state: download [fraction] (null before it's known),
/// or [applying] once the download is done and the update is being applied
/// (the AppImage restart).
class _UpdateProgress {
  const _UpdateProgress({
    this.fraction,
    this.applying = false,
    this.detail,
    this.steps = const [],
    this.done = 0,
  });
  final double? fraction;
  final bool applying;

  /// I pezzi da scaricare (APK base e patch) e quanti sono gia' scaricati.
  final List<PatchStepInfo> steps;
  final int done;

  _UpdateProgress copyWith({
    double? fraction,
    String? detail,
    List<PatchStepInfo>? steps,
    int? done,
  }) =>
      _UpdateProgress(
        fraction: fraction ?? this.fraction,
        applying: applying,
        detail: detail ?? this.detail,
        steps: steps ?? this.steps,
        done: done ?? this.done,
      );

  /// Cosa sta facendo l'aggiornamento in questo momento (testo in italiano).
  final String? detail;
}

/// Modal progress dialog for an in-app update download, with a cancel button.
class _UpdateProgressDialog extends StatelessWidget {
  const _UpdateProgressDialog(
      {required this.progress, required this.onCancel, this.headline});

  final ValueListenable<_UpdateProgress> progress;

  /// Cosa si sta aggiornando, per esempio "dalla build 120 alla 125".
  final String? headline;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('update-progress-dialog'),
      title: Text(appL10n(context).updateDownloadingTitle),
      content: ValueListenableBuilder<_UpdateProgress>(
        valueListenable: progress,
        builder: (context, value, _) {
          final l10n = appL10n(context);
          final label = value.applying
              ? l10n.updateRestarting
              : value.fraction == null
                  ? l10n.updatePreparing
                  : l10n.updateDownloadingPercent((value.fraction! * 100)
                      .round());
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (headline != null) ...[
                Text(headline!,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
              ],
              Text(label),
              if (value.steps.length > 1) ...[
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: SingleChildScrollView(
                    child: Column(
                      key: const ValueKey('update-steps-list'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < value.steps.length; i++)
                          _UpdateStepRow(
                            step: value.steps[i],
                            done: i < value.done,
                            current: i == value.done,
                          ),
                      ],
                    ),
                  ),
                ),
              ] else if (value.detail != null) ...[
                const SizedBox(height: 4),
                Text(value.detail!),
              ],
              const SizedBox(height: 16),
              // Indeterminate bar (null value) while applying/restarting.
              LinearProgressIndicator(
                  value: value.applying ? null : value.fraction),
            ],
          );
        },
      ),
      actions: [
        TextButton(
          key: const ValueKey('update-progress-cancel'),
          onPressed: onCancel,
          child: Text(appL10n(context).cancel),
        ),
      ],
    );
  }
}

/// Una riga della lista dei pezzi da scaricare: spunta blu se scaricato,
/// rotellina se e' quello in corso, cerchio vuoto se deve ancora partire.
class _UpdateStepRow extends StatelessWidget {
  const _UpdateStepRow(
      {required this.step, required this.done, required this.current});

  final PatchStepInfo step;
  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final mb = (step.size / (1024 * 1024)).toStringAsFixed(1);
    final Widget icon = done
        ? const Icon(Icons.check_circle,
            key: ValueKey('update-step-done'), color: Colors.blue, size: 22)
        : current
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5))
            : const Icon(Icons.radio_button_unchecked,
                color: Colors.grey, size: 22);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 24, height: 24, child: Center(child: icon)),
          const SizedBox(width: 12),
          Expanded(child: Text(step.label)),
          Text('$mb MB'),
        ],
      ),
    );
  }
}
