import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pdf_document/pdf_document.dart' show PdfOcrSpan;

import 'ocr_cache.dart';
import 'ocr_job_store.dart';
import 'ocr_status.dart';

export 'ocr_status.dart';

/// Web stub for [OnDeviceOcr]: on-device OCR needs ONNX Runtime (FFI /
/// dart:io), which dart2js can't compile, so the web build gets this no-op
/// instead. [isSupported] is false, so the OCR menu action is never shown.
class OnDeviceOcr {
  OnDeviceOcr();

  /// Never active on the web; present so the app bar's listener compiles.
  final ValueNotifier<OcrJobStatus?> status = ValueNotifier(null);

  /// La memoria dell'OCR già fatto. Sul web non viene mai riempita.
  late final OcrCache cache = OcrCache(openOcrJobStorage());

  /// On-device OCR is unavailable on the web.
  static bool get isSupported => false;

  bool get isBusy => false;

  void cancel() {}

  void switchMode({required bool fast}) {}
  Future<void> acknowledgeResult(Uint8List result) async {}
  Future<void> recover(
    BuildContext context, {
    required void Function(String) onToast,
    required void Function(Uint8List, String) onComplete,
  }) async {}

  void dispose() => status.dispose();

  /// Vero se l'OCR puo' partire senza chiedere di scaricare il modello.
  Future<bool> isModelReady() => Future.value(false);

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
    if (!automatic) onToast('L\'OCR su questo sistema non è ancora disponibile.');
  }
}
