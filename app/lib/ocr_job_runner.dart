import 'dart:async';

import 'package:pdf_document/pdf_document.dart';
import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:pdf_ocr_ondevice/pdf_ocr_ondevice.dart';
import 'ocr_background.dart';
import 'ocr_diag.dart';
import 'ocr_fast.dart';
import 'ocr_jobs.dart';
import 'ocr_report.dart';
import 'ocr_status.dart';

typedef NativeOcrJobRunner = Future<void> Function(
    OcrJobs jobs, OcrSavedJob job,
    {void Function(OcrSavedJob)? onProgress,
    bool Function()? shouldPause,
    OcrCancellation? cancellation});

Future<void> executeNativeOcrJob(OcrJobs jobs, OcrSavedJob job,
    {void Function(OcrSavedJob)? onProgress,
    bool Function()? shouldPause,
    OcrCancellation? cancellation}) async {
  final manager = PdfOcrModelManager();
  OnDeviceOcrEngine? engine;
  final fast = FastOcr.selected;
  FastOcr.engine.value = 'Paddle';
  FastOcr.resetReport();
  final report = OcrReport(
      fast: fast,
      pageCount: job.pageCount,
      done: job.nextPage,
      background: OcrBackgroundService.active);
  // Cache delle immagini decodificate solo per questo OCR: la cache condivisa
  // col visualizzatore non si riempie di scansioni, e le texture di ogni
  // pagina si rilasciano appena la pagina e' letta (utile soprattutto su
  // Windows, dove restavano in memoria dopo l'OCR).
  final ocrImages = PdfImageCache(maxBytes: 64 * 1024 * 1024);
  final rasterizer =
      _DiagRasterizer(PdfRendererOcrRasterizer(imageCache: ocrImages));
  await OcrDiag.inizio('${fast ? 'veloce' : 'lento'}, ${job.pageCount} pagine, '
      'gia\' lette ${job.nextPage}');
  try {
    final source = await jobs.source(job);
    final editor = PdfEditor(PdfDocument.open(source));
    if (editor.document.pageCount != job.pageCount) {
      throw const FormatException(
          'OCR job page count does not match its snapshot');
    }
    final model =
        fast ? PdfOcrModels.ppOcrV5Mobile : PdfOcrModels.ppOcrV6Medium;
    if (!await manager.isDownloaded(model)) {
      job.workPhase = OcrPhase.downloading;
      await jobs.save(job);
      onProgress?.call(job);
      // Annullando non si aspetta la fine dello scaricamento: continua da solo
      // in secondo piano e il modello resta pronto per la prossima volta.
      final download = manager.download(model);
      await (cancellation == null ? download : cancellation.guard(download));
    }
    if ((cancellation?.isCancelled ?? false) ||
        await jobs.isCancelled(job.id)) {
      job.state = OcrJobState.cancelled;
      await jobs.save(job);
      return;
    }
    job.workPhase = OcrPhase.preparing;
    await jobs.save(job);
    final paddle =
        await OnDeviceOcrEngine.fromDownloadedModel(manager, model);
    engine = paddle;
    final PdfOcrEngine reader = FastOcr.isSupported
        ? AllOcrEngines([paddle, MlKitOcrEngine(tiles: fast ? 1 : 3)])
        : paddle;
    if (cancellation?.isCancelled ?? false) {
      job.state = OcrJobState.cancelled;
      await jobs.save(job);
      return;
    }
    await jobs.run(
      job,
      shouldPause: shouldPause,
      cancellation: cancellation,
      onProgress: (progress) {
        onProgress?.call(progress);
      },
      recognize: (i) async {
        if (job.automatic && !pageNeedsOcr(editor.document, i)) {
          return [];
        }
        final hadText = !pageNeedsOcr(editor.document, i);
        final paddleBefore = FastOcr.paddleTexts;
        final mlKitBefore = FastOcr.mlKitWords;
        final time = Stopwatch()..start();
        try {
          final spans = await editor.recognizeOcr(i, reader,
              // Il lento legge la pagina piu' grande.
              pixelRatio: OcrRunnerEngine.pixelRatioFor(editor.document.page(i),
                  target: fast ? 3 : 4),
              rasterizer: rasterizer);
          report.page('Pagina ${i + 1}: '
              '${hadText ? 'AVEVA GIA\' TESTO, ' : ''}'
              'Paddle ${FastOcr.paddleTexts - paddleBefore} testi, '
              'ML Kit ${FastOcr.mlKitWords - mlKitBefore} parole in più, '
              '${FastOcr.failed.isEmpty ? '' : 'ERRORE ${FastOcr.failed.join(' e ')}, '}'
              '${time.elapsed.inSeconds} s');
          return spans;
        } finally {
          ocrImages.clear();
        }
      },
      finish: (recognized) async {
        report.finished(recognized);
        for (final entry in recognized.entries) {
          writeOcrPage(editor, entry.key, entry.value);
        }
        return editor.save();
      },
    );
  } on OcrJobCancelled {
    report.cancelled();
    job.state = OcrJobState.cancelled;
    await jobs.save(job);
  } catch (error) {
    report.failed(error);
    job
      ..state = OcrJobState.failed
      ..error = error.toString();
    await jobs.save(job);
    rethrow;
  } finally {
    await OcrDiag.fine('stato ${job.state.name}, pagine ${job.nextPage}/'
        '${job.pageCount}${(shouldPause?.call() ?? false) ? ', MESSO IN PAUSA' : ''}'
        '${job.error == null ? '' : ', errore ${job.error}'}');
    final disposing = engine?.dispose();
    if (cancellation?.isCancelled ?? false) {
      // Il motore si ferma alla prossima chiamata al modello: non si tiene
      // fermo l'esito dell'annullamento (e il pulsante nella barra) fino ad
      // allora.
      unawaited(disposing?.catchError((Object _) {}));
    } else {
      await disposing;
    }
    manager.close();
    ocrImages.dispose();
  }
}

/// Segna nel log l'inizio e la fine del disegno di ogni pagina.
class _DiagRasterizer extends PdfOcrRasterizer {
  const _DiagRasterizer(this.inner);

  final PdfOcrRasterizer inner;

  @override
  Future<PdfOcrPageImage> rasterize(
    PdfPage page, {
    required int pageIndex,
    required double pixelRatio,
  }) async {
    OcrDiag.passo('pagina ${pageIndex + 1}: disegno');
    final image = await inner.rasterize(page,
        pageIndex: pageIndex, pixelRatio: pixelRatio);
    OcrDiag.passo('pagina ${pageIndex + 1}: disegnata');
    return image;
  }
}
