import 'dart:ui' as ui;

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf_document/pdf_document.dart' show PdfDocument, PdfOcrSpan;
import 'package:pdf_graphics/pdf_graphics.dart' show pdfPageLooksScanned;

/// La scelta lento/veloce e il motore ML Kit (solo Android).
abstract final class FastOcr {
  /// Vero solo per il lavoro in cui l'utente ha scelto "veloce". In lento
  /// e in veloce lavorano tutti e due gli OCR, Paddle e ML Kit.
  static bool selected = false;

  /// L'OCR al lavoro in questo momento: lo mostra il riquadro in alto.
  static final ValueNotifier<String> engine = ValueNotifier('Paddle');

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
    for (final engine in engines) {
      FastOcr.engine.value = engine is MlKitOcrEngine ? 'ML Kit' : 'Paddle';
      for (final span in await engine.recognize(page)) {
        final x = (span.bounds.left + span.bounds.right) / 2;
        final y = (span.bounds.bottom + span.bounds.top) / 2;
        final word = span.text.toLowerCase();
        final known = out.any((other) =>
            x >= other.bounds.left &&
            x <= other.bounds.right &&
            y >= other.bounds.bottom &&
            y <= other.bounds.top &&
            other.text.toLowerCase().contains(word));
        if (!known) out.add(span);
      }
    }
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
