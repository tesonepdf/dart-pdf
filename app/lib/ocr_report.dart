import 'dart:async';

import 'package:pdf_document/pdf_document.dart' show PdfOcrSpan;

import 'app_info.dart';
import 'app_log.dart';
import 'log_upload.dart';
import 'ocr_fast.dart';

/// Il resoconto di un lavoro OCR, per capire dal Log cosa ha letto ogni
/// motore senza screenshot. Contiene conteggi e le parole ripetute, non il
/// testo del documento.
class OcrReport {
  OcrReport(
      {required this.fast,
      required this.pageCount,
      int done = 0,
      bool background = false}) {
    _send('INIZIATO, pagine gia\' lette: $done, '
        'servizio in background: ${background ? 'si' : 'NO'}');
  }

  final bool fast;
  final int pageCount;
  final Stopwatch _time = Stopwatch()..start();
  final List<String> _pages = [];

  void page(String line) {
    _pages.add(line);
    _send('IN CORSO');
  }

  void finished(Map<int, List<PdfOcrSpan>> spans) {
    final words = <String, int>{};
    for (final page in spans.values) {
      for (final span in page) {
        for (final word in span.text
            .toLowerCase()
            .split(RegExp(r'[^a-zàèéìòù]+'))) {
          if (word.length >= 4) words[word] = (words[word] ?? 0) + 1;
        }
      }
    }
    final repeated = words.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    _send('FINITO\n'
        'Testi: ${spans.values.fold(0, (n, p) => n + p.length)}, '
        'parole diverse: ${words.length}\n'
        'Parole piu\' frequenti: '
        '${repeated.take(30).map((e) => '${e.key} ${e.value}').join(', ')}');
  }

  void failed(Object error) => _send('FALLITO: $error');

  void cancelled() => _send('ANNULLATO');

  void _send(String state) {
    final text = [
      'DartPDF ${AppInfo.displayVersion}',
      'OCR ${fast ? 'veloce' : 'lento'} '
          '${FastOcr.redo ? 'da capo' : 'in aggiunta'}, $pageCount pagine, '
          '${_time.elapsed.inSeconds} s: $state',
      ..._pages,
    ].join('\n');
    AppLog.instance.info('OCR', text);
    unawaited(uploadOcrReport(text));
  }
}
