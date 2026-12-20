import 'dart:typed_data';

import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';

// Ripara PDF: il motore apre già i file con la tabella dei riferimenti
// rovinata (cerca gli oggetti uno a uno), ma il file resta com'è e a ogni
// apertura rifà la ricerca. Qui il documento aperto si riscrive da zero: si
// copiano solo gli oggetti raggiungibili dal catalogo, con una tabella nuova
// e pulita, senza le revisioni rotte e senza oggetti orfani. Il risultato si
// riapre e si controlla che le pagine siano tutte.

/// Il risultato di una riparazione.
class PdfRepairResult {
  const PdfRepairResult(
      {required this.bytes,
      required this.pages,
      required this.bytesBefore});

  final Uint8List bytes;
  final int pages;
  final int bytesBefore;
}

/// Riscrive [bytes] in un file pulito. Solleva [FormatException] se il file
/// non ha pagine o se la copia ne ha di meno.
PdfRepairResult repairPdf(Uint8List bytes, {String? password}) {
  final document = PdfDocument.open(bytes, password: password ?? '');
  final pages = document.pageCount;
  if (pages < 1) {
    throw const FormatException('il file non ha pagine da riparare');
  }
  final rewritten = CosCompactor(
    document.cos,
    recompressStreams: false,
  ).run().bytes;
  final check = PdfDocument.open(rewritten, password: password ?? '');
  if (check.pageCount != pages) {
    throw FormatException(
        'la copia ha ${check.pageCount} pagine su $pages: non la uso');
  }
  return PdfRepairResult(
      bytes: rewritten, pages: pages, bytesBefore: bytes.length);
}

/// Per `compute`: solo i byte, senza password.
PdfRepairResult repairPdfBytes(Uint8List bytes) => repairPdf(bytes);
