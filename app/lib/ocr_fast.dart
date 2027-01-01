import 'dart:ui' as ui;

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf_document/pdf_document.dart'
    show PdfDocument, PdfEditor, PdfOcrEditing, PdfOcrSpan;
import 'package:pdf_graphics/pdf_graphics.dart'
    show PdfTextExtractor, pdfPageLooksScanned;

import 'app_log.dart';
import 'ocr_diag.dart';

/// La scelta lento/veloce e il motore ML Kit (solo Android).
abstract final class FastOcr {
  /// Vero solo per il lavoro in cui l'utente ha scelto "veloce". In lento
  /// e in veloce lavorano tutti e due gli OCR, Paddle e ML Kit.
  static bool selected = false;

  /// L'OCR al lavoro in questo momento: lo mostra il riquadro in alto.
  static final ValueNotifier<String> engine = ValueNotifier('Paddle');

  /// Testi letti da Paddle e parole aggiunte da ML Kit nell'ultimo lavoro,
  /// e i motori che non sono riusciti: il resoconto mostrato alla fine.
  static int paddleTexts = 0;
  static int mlKitWords = 0;
  static final Set<String> failed = {};

  static void resetReport() {
    paddleTexts = 0;
    mlKitWords = 0;
    failed.clear();
  }

  static String get report =>
      'OCR finito. Paddle: ${failed.contains('Paddle') ? 'ERRORE' : '$paddleTexts testi'}. '
      'ML Kit: ${failed.contains('ML Kit') ? 'ERRORE' : '$mlKitWords parole in più'}.';

  /// Vero con "Rifai OCR da capo": il risultato di prima si butta. Falso: il
  /// nuovo OCR aggiunge solo quello che manca.
  static bool redo = false;

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
}

/// Legge la pagina con ogni motore di [engines] e unisce le parole: vale il
/// primo, gli altri aggiungono cio' che manca in quel punto.
class AllOcrEngines implements PdfOcrEngine {
  AllOcrEngines(this.engines);

  final List<PdfOcrEngine> engines;

  @override
  Future<List<PdfOcrSpan>> recognize(PdfOcrPageImage page) async {
    final out = <PdfOcrSpan>[];
    Object? error;
    var working = 0;
    for (final engine in engines) {
      final name = engine is MlKitOcrEngine ? 'ML Kit' : 'Paddle';
      FastOcr.engine.value = name;
      OcrDiag.passo('lettura con $name');
      // Se un motore fallisce, l'altro legge lo stesso.
      final List<PdfOcrSpan> spans;
      try {
        spans = await engine.recognize(page);
        working++;
      } catch (e, stack) {
        error = e;
        FastOcr.failed.add(name);
        AppLog.instance.error('OCR $name', e, stack);
        continue;
      }
      final before = out.length;
      addMissingSpans(out, spans);
      if (engine is MlKitOcrEngine) {
        FastOcr.mlKitWords += out.length - before;
      } else {
        FastOcr.paddleTexts += out.length - before;
      }
    }
    if (working == 0 && error != null) throw error;
    return out;
  }
}

class MlKitOcrEngine implements PdfOcrEngine {
  MlKitOcrEngine({this.tiles = 1});

  /// Oltre alla pagina intera la rilegge in [tiles] x [tiles] riquadri
  /// ingranditi (1 = solo la pagina intera).
  final int tiles;

  static const _channel = MethodChannel('dev.milanko.dartpdf/mlkit');

  @override
  Future<List<PdfOcrSpan>> recognize(PdfOcrPageImage page) async {
    final png = await page.image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) return const [];
    final lines = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
        'recognize', {'png': png.buffer.asUint8List(), 'tiles': tiles});
    return [
      for (final line in lines ?? const <Map<dynamic, dynamic>>[])
        PdfOcrSpan(
          text: line['text'] as String,
          bounds: page.userSpaceRect(ui.Rect.fromLTRB(
              (line['left'] as num).toDouble(),
              (line['top'] as num).toDouble(),
              (line['right'] as num).toDouble(),
              (line['bottom'] as num).toDouble())),
          confidence: 1,
        ),
    ];
  }
}

/// Pagina su cui non si puo' cercare: una scansione, oppure un'immagine senza
/// nessun testo anche se non riempie il foglio (una foto larga su un A4).
bool pageNeedsOcr(PdfDocument document, int page) =>
    pdfPageLooksScanned(document, page) ||
    pdfPageLooksScanned(document, page,
        minImageCoverage: 0.2, maxTextChars: 0);

/// Basta una delle prime tre pagine.
bool documentNeedsOcr(PdfDocument document) {
  for (var i = 0; i < document.pageCount && i < 3; i++) {
    if (pageNeedsOcr(document, i)) return true;
  }
  return false;
}

/// Aggiunge a [into] i testi di [spans] che in quel punto non ci sono gia'.
void addMissingSpans(List<PdfOcrSpan> into, Iterable<PdfOcrSpan> spans) {
  for (final span in spans) {
    final x = (span.bounds.left + span.bounds.right) / 2;
    final y = (span.bounds.bottom + span.bounds.top) / 2;
    final word = span.text.trim().toLowerCase();
    final known = into.any((other) =>
        x >= other.bounds.left &&
        x <= other.bounds.right &&
        y >= other.bounds.bottom &&
        y <= other.bounds.top &&
        other.text.toLowerCase().contains(word));
    if (!known) into.add(span);
  }
}

/// Scrive il testo letto sulla pagina: da capo se l'ha chiesto l'utente,
/// altrimenti solo cio' che ancora manca.
void writeOcrPage(PdfEditor editor, int page, List<PdfOcrSpan> spans) {
  if (spans.isEmpty) return;
  if (FastOcr.redo) {
    editor.removeTextLayer(page);
    editor.injectTextLayer(page, spans);
    return;
  }
  final present = [
    for (final run in PdfTextExtractor.extract(editor.document, page).runs)
      PdfOcrSpan(text: run.text, bounds: run.bounds),
  ];
  final before = present.length;
  addMissingSpans(present, spans);
  editor.injectTextLayer(page, present.sublist(before));
}
