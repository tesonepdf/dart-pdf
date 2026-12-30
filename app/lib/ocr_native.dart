import 'dart:async';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_ocr_ondevice/pdf_ocr_ondevice.dart';

import 'app_log.dart';
import 'l10n/app_l10n.dart';
import 'l10n/app_localizations.dart';
import 'ocr_fast.dart';
import 'ocr_background.dart';
import 'ocr_cache.dart';
import 'ocr_jobs.dart';
import 'ocr_job_store.dart';
import 'ocr_job_runner.dart';
import 'ocr_lifecycle.dart';
import 'ocr_status.dart';

export 'ocr_status.dart';

/// Drives the app's on-device OCR flow: download the model (once, behind a
/// quick confirm), then run it over every page of a document - in the
/// open app, so the user keeps interacting with the PDF while a long
/// (hundreds of pages) job runs. Completed pages are saved for resuming after
/// the app closes or pauses. Progress is published on [status] for an
/// app-bar indicator; [cancel] stops it.
///
/// All of the heavy work lives in [pdf_ocr_ondevice]; this is just the app's
/// orchestration - model gating, the download prompt, progress reporting, and
/// turning failures into a toast.
class OnDeviceOcr {
  OnDeviceOcr({OcrJobs? jobs, NativeOcrJobRunner? runJob, OcrCache? cache})
      : _jobs = jobs ?? OcrJobs(openOcrJobStorage()),
        _runJob = runJob ?? executeNativeOcrJob,
        _cacheOverride = cache;

  final PdfOcrModelManager _manager = PdfOcrModelManager();
  PdfOcrModel get _model => FastOcr.selected
      ? PdfOcrModels.ppOcrV5Mobile
      : PdfOcrModels.ppOcrV6Medium;

  /// The current job's progress, or null when nothing is running. The app bar
  /// listens to this to show a progress chip with a cancel button.
  final ValueNotifier<OcrJobStatus?> status = ValueNotifier(null);

  bool _cancelled = false;

  /// Il segnale di stop del lavoro in corso (o che sta per partire); vedi [cancel].
  OcrCancellation? _cancellation;
  bool _disposed = false;
  String? _jobId;
  bool _recovering = false;
  final OcrJobs _jobs;
  final NativeOcrJobRunner _runJob;
  final OcrCache? _cacheOverride;

  /// La memoria dell'OCR già fatto (testo per pagina, per impronta del file):
  /// riaprendo lo stesso documento il testo si rimette subito, senza rifare la
  /// scansione.
  late final OcrCache cache = _cacheOverride ?? OcrCache(_jobs.storage);
  late final OcrResultDelivery _delivery = OcrResultDelivery(_jobs);

  void _status(OcrJobStatus? value) {
    if (!_disposed) status.value = value;
  }

  Future<void> acknowledgeResult(Uint8List result) async {
    await _delivery.acknowledge(result);
  }

  Future<void> recover(
    BuildContext context, {
    required void Function(String) onToast,
    required void Function(Uint8List, String) onComplete,
  }) async {
    if (isBusy || _disposed || _recovering || ocrShouldPause) return;
    _recovering = true;
    try {
      for (final job in await _jobs.list()) {
        if (_disposed || !context.mounted) return;
        if (job.state == OcrJobState.cancelled ||
            await _jobs.isCancelled(job.id)) {
          await _jobs.delete(job.id);
          continue;
        }
        if (job.state == OcrJobState.failed) continue;
        // Rimasto "in lettura": l'app è stata chiusa mentre lavorava.
        if (job.state == OcrJobState.running) {
          final reason = await OcrBackgroundService.exitReason();
          AppLog.instance.error(
              'OCR',
              'Interrotto: app chiusa a pagina ${job.nextPage + 1} di '
                  '${job.pageCount} di "${job.title}". '
                  'Ultima chiusura: ${reason ?? 'sconosciuta'}');
        }
        if (_disposed || !context.mounted) return;
        await _runSaved(job,
            onToast: onToast,
            onComplete: (bytes) => onComplete(bytes, job.title),
            l10n: appL10n(context));
      }
    } on MissingPluginException {
      // Hosts without the app storage plugin have no persisted jobs.
    } catch (e) {
      if (!_disposed && context.mounted) {
        onToast(appL10n(context).ocrFailed(e.toString()));
      }
    } finally {
      _jobId = null;
      _status(null);
      _recovering = false;
    }
  }

  Future<void> _runSaved(
    OcrSavedJob job, {
    required void Function(String) onToast,
    required AppLocalizations l10n,
    void Function(Uint8List)? onComplete,
    void Function(Map<int, List<PdfOcrSpan>>)? onRecognized,
  }) async {
    _jobId = job.id;
    final cancellation = _cancellation = OcrCancellation();
    void progress(OcrSavedJob j) {
      // Dopo l'annullamento la barra non torna ad avanzare.
      if (cancellation.isCancelled) return;
      final page = (j.nextPage + 1).clamp(1, j.pageCount);
      _status(OcrJobStatus(
        phase: j.workPhase,
        title: j.title,
        page: page,
        pageCount: j.pageCount,
      ));
      // La notifica del servizio in background segue la pagina in corso.
      unawaited(OcrBackgroundService.update(
          title: j.title, page: page, pageCount: j.pageCount));
    }
    _status(OcrJobStatus(phase: OcrPhase.preparing, title: job.title));
    if (job.state != OcrJobState.complete) {
      final lease = await _jobs.storage.claim(job.id);
      if (lease == null) return;
      try {
        // Re-read only after ownership: another window may have finished or
        // adopted the job since this observer listed it.
        final current = await _jobs.read(job.id);
        if (current == null) return;
        job = current;
        if (job.state != OcrJobState.complete &&
            job.state != OcrJobState.cancelled) {
          // Servizio in primo piano (Android): l'OCR continua anche se
          // apri un'altra app. Parte ora, con l'app ancora davanti.
          await OcrBackgroundService.start(
              title: job.title,
              page: (job.nextPage + 1).clamp(1, job.pageCount),
              pageCount: job.pageCount);
          await _runJob(_jobs, job,
              onProgress: progress,
              shouldPause: () => _disposed || ocrShouldPause,
              cancellation: cancellation);
          if (job.state == OcrJobState.pending) {
            AppLog.instance.error(
                'OCR',
                'Sospeso a pagina ${job.nextPage + 1} di ${job.pageCount} di '
                    '"${job.title}": app in secondo piano '
                    'senza il servizio di OCR');
          }
        }
      } finally {
        await OcrBackgroundService.stop();
        await lease.release();
      }
    }
    if (_disposed) return;
    if (job.state == OcrJobState.complete) {
      if (onRecognized != null) {
        final recognized = await _jobs.recognized(job);
        // Il testo letto resta in memoria: alla prossima apertura dello
        // stesso file non si rifà la scansione.
        await _remember(cache, job.sourceHash, job.pageCount, recognized);
        final stable = job.stableKey;
        if (stable != null) {
          await _remember(cache, stable, job.pageCount, recognized);
        }
        onRecognized(recognized);
        // Keep the established live-session revision guard. A completed live
        // callback consumes this job; an interrupted job recovers as a copy.
        await _jobs.delete(job.id);
      } else {
        final result = await _delivery.take(job);
        if (result == null) return;
        final recognized = await _jobs.recognized(job);
        await _remember(cache, job.sourceHash, job.pageCount, recognized);
        final stable = job.stableKey;
        if (stable != null) {
          await _remember(cache, stable, job.pageCount, recognized);
        }
        final spans = recognized.values.fold<int>(0, (n, s) => n + s.length);
        onComplete?.call(result);
        onToast(l10n.ocrResult(spans));
      }
    } else if (job.state == OcrJobState.cancelled) {
      await _jobs.delete(job.id);
      if (_restartAsFast == null) onToast(l10n.ocrCancelled);
    } else if (job.state == OcrJobState.failed) {
      onToast(l10n.ocrFailed(job.error ?? 'OCR worker stopped'));
    }
    _jobId = null;
    _status(null);
  }

  /// Set when the user turns down the model download for an automatic run:
  /// later scans this session don't ask again (the Settings switch or the
  /// OCR menu item still can).
  bool _autoDeclined = false;

  /// Whether on-device OCR can run on this platform at all.
  static bool get isSupported => PdfOcrModelManager.isSupported;

  /// Whether a job is in flight (only one runs at a time).
  bool get isBusy => status.value != null || _recovering;

  void dispose() {
    _disposed = true;
    _delivery.dispose();
    _manager.close();
    status.dispose();
  }

  /// Asks the running job to stop. The page in flight and any model download
  /// are abandoned at once; the job then bails without producing a result.
  void cancel() {
    if (isBusy) {
      _cancelled = true;
      _cancellation?.cancel();
      final id = _jobId;
      if (id != null) unawaited(_jobs.cancel(id));
    }
  }

  /// Vero se l'OCR puo' partire senza chiedere di scaricare il modello.
  Future<bool> isModelReady() => _manager.isDownloaded(_model);

  /// Starts a resumable OCR job over [bytes] in the open app and returns once it
  /// finishes (so the caller can `unawaited` it). On success [onComplete] is
  /// handed the OCR'd PDF - or, when [onRecognized] is given instead, the
  /// recognized spans by page index, for the caller to lay onto its live
  /// session (and toast about) itself. Cancellation and failures are reported
  /// through [onToast] and leave both uncalled. A one-time confirm-download
  /// dialog may show first (hence [context]); after that nothing blocks the UI.
  ///
  /// An [automatic] job (a scan was just opened) stays quiet where a user's
  /// request would explain itself: it doesn't toast when another job is
  /// running, only recognizes pages that look scanned, and once its download
  /// prompt is declined it doesn't ask again this session.
  Future<void> start(
    BuildContext context, {
    required Uint8List bytes,
    required String title,
    required void Function(String message) onToast,
    void Function(Uint8List result)? onComplete,
    void Function(Map<int, List<PdfOcrSpan>> spans)? onRecognized,
    bool automatic = false,
    bool fast = false,
  }) async {
    final l10n = appL10n(context);
    if (isBusy) {
      if (!automatic) onToast(l10n.ocrAlreadyRunning);
      return;
    }
    if (!isSupported) {
      if (!automatic) onToast(l10n.ocrNotAvailable);
      return;
    }
    _cancelled = false;
    // Di serie si parte lenti; il veloce si sceglie dal menu o dalla X.
    FastOcr.selected = fast;
    if (automatic) FastOcr.redo = false;
    _restartAsFast = null;
    _status(OcrJobStatus(phase: OcrPhase.preparing, title: title));

    // Make sure the model is present (download it on first use).
    try {
      if (!await _manager.isDownloaded(_model)) {
        if (automatic && _autoDeclined) {
          _status(null);
          return;
        }
        if (!context.mounted) {
          _status(null);
          return;
        }
        final approved = await _confirmDownload(context);
        if (approved != true) {
          if (automatic) _autoDeclined = true;
          _status(null);
          return;
        }
      }
    } catch (e) {
      _status(null);
      onToast(l10n.ocrDownloadFailed(e.toString()));
      return;
    }
    if (_cancelled) {
      _status(null);
      onToast(l10n.ocrCancelled);
      return;
    }

    try {
      if (!automatic) await _jobs.forget(bytes);
      while (true) {
        final job = await _jobs.create(bytes, title, automatic: automatic);
        await _runSaved(job,
            l10n: l10n,
            onToast: onToast,
            onComplete: onComplete,
            onRecognized: onRecognized);
        final next = _restartAsFast;
        if (next == null || _disposed) break;
        _restartAsFast = null;
        _cancelled = false;
        FastOcr.selected = next;
        _status(OcrJobStatus(phase: OcrPhase.preparing, title: title));
      }
    } catch (e) {
      if (!_disposed) onToast(l10n.ocrFailed(e.toString()));
    } finally {
      FastOcr.selected = false;
      _jobId = null;
      _status(null);
    }
  }

  /// Tiene in memoria il risultato: sommato a quello di prima, o al suo posto
  /// se l'utente ha chiesto di rifare da capo.
  Future<void> _remember(OcrCache cache, String key, int pageCount,
      Map<int, List<PdfOcrSpan>> recognized) async {
    final old = FastOcr.redo
        ? null
        : await cache.loadQuietly(key, pageCount: pageCount);
    // Un veloce da solo non si ricorda: alla riapertura si rilegge lento.
    if (old == null && FastOcr.selected && !FastOcr.redo) return;
    final all = <int, List<PdfOcrSpan>>{
      for (var i = 0; i < pageCount; i++) i: [...?old?[i]],
    };
    for (final MapEntry(key: page, value: spans) in recognized.entries) {
      addMissingSpans(all[page] ??= [], spans);
    }
    await cache.saveQuietly(key, pageCount, all);
  }

  bool? _restartAsFast;

  /// Ferma il lavoro in corso e lo rifa' lento o veloce.
  void switchMode({required bool fast}) {
    if (!isBusy) return;
    _restartAsFast = fast;
    cancel();
  }

  Future<bool?> _confirmDownload(BuildContext context) {
    final size = _model.approxSizeBytes;
    final sizeText = size == null
        ? ''
        : ' ${appL10n(context).ocrModelApproxSize((size / 1024 / 1024).round())}';
    return showPdfDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('ocr-download-confirm'),
        title: Text(appL10n(context).ocrDownloadPromptTitle),
        content: Text(
          appL10n(context).ocrDownloadPromptBody(sizeText, _model.displayName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(appL10n(context).cancel),
          ),
          PdfDialogSubmit.action(
              onSubmit: () => Navigator.of(context).pop(true),
              child: FilledButton(
                key: const ValueKey('ocr-download-confirm-ok'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(appL10n(context).ocrDownload),
              )),
        ],
      ),
    );
  }
}
