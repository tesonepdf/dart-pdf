import 'dart:ui' as ui;

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf_document/pdf_document.dart' show PdfOcrSpan;

/// L'OCR veloce (ML Kit, solo Android). Quello preciso e' PP-OCRv6 medium.
abstract final class FastOcr {
  /// Vero solo per il lavoro in cui l'utente ha scelto "veloce".
  static bool selected = false;

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
}

class MlKitOcrEngine implements PdfOcrEngine {
  static const _channel = MethodChannel('dev.milanko.dartpdf/mlkit');

  @override
  Future<List<PdfOcrSpan>> recognize(PdfOcrPageImage page) async {
    final png = await page.image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) return const [];
    final lines = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
        'recognize', {'png': png.buffer.asUint8List()});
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
