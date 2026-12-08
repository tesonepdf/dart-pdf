import 'dart:convert' show utf8;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_graphics/pdf_graphics.dart' show PdfTextExtractor;

import 'word/word_docx.dart';
import 'word/word_layout.dart';
import 'word/word_legacy.dart';
import 'word/word_model.dart';

export 'word/word_model.dart' show WordReport;

/// Convertitore interno di Word (`.docx`, `.doc`) e RTF in PDF, senza
/// LibreOffice: tabelle, elenchi, stili, immagini, intestazioni e piedi di
/// pagina per il `.docx`; testo per il `.doc` vecchio. Dopo la conversione
/// controlla il PDF contro il file originale (vedi [WordReport]).

/// Il tipo di file Word riconosciuto.
enum WordKind { docx, doc, rtf }

/// Nome con estensione `.doc` o `.docx`.
bool isWordFileName(String name) {
  final n = name.toLowerCase();
  return n.endsWith('.doc') || n.endsWith('.docx');
}

/// Riconosce un file Word dai primi byte (qualunque sia il nome): ZIP con
/// `word/document.xml`, contenitore OLE o RTF. Null se non e' un file Word.
WordKind? sniffWord(Uint8List b) {
  if (b.length < 8) return null;
  if (b[0] == 0x7B && b[1] == 0x5C && b[2] == 0x72 && b[3] == 0x74) {
    return WordKind.rtf;
  }
  if (b[0] == 0xD0 &&
      b[1] == 0xCF &&
      b[2] == 0x11 &&
      b[3] == 0xE0 &&
      b[4] == 0xA1 &&
      b[5] == 0xB1) {
    return WordKind.doc;
  }
  if (b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04) {
    try {
      final archive = ZipDecoder().decodeBytes(b);
      if (archive.findFile('word/document.xml') != null) return WordKind.docx;
    } catch (_) {}
  }
  return null;
}

/// Estensione di un file Office dentro uno zip (`xlsx`, `pptx`, `odt`, `ods`,
/// `odp`), o null. Serve per i file condivisi senza estensione nel nome.
String? sniffOfficeZip(Uint8List b) {
  if (b.length < 8 || b[0] != 0x50 || b[1] != 0x4B || b[2] != 0x03 || b[3] != 0x04) {
    return null;
  }
  try {
    final archive = ZipDecoder().decodeBytes(b);
    if (archive.findFile('xl/workbook.xml') != null) return 'xlsx';
    if (archive.findFile('ppt/presentation.xml') != null) return 'pptx';
    final mime = archive.findFile('mimetype');
    if (mime != null) {
      final t = utf8.decode(mime.content as List<int>, allowMalformed: true);
      if (t.contains('opendocument.text')) return 'odt';
      if (t.contains('opendocument.spreadsheet')) return 'ods';
      if (t.contains('opendocument.presentation')) return 'odp';
    }
  } catch (_) {}
  return null;
}


/// Il PDF e il controllo del PDF contro il file originale.
class WordResult {
  const WordResult(this.pdf, this.report);

  final Uint8List pdf;
  final WordReport report;
}

/// Converte [bytes] (un file Word o RTF) in PDF. Lancia [FormatException] se
/// il file non e' leggibile.
WordResult wordBytesToPdf(Uint8List bytes) {
  final kind = sniffWord(bytes);
  if (kind == null) {
    throw const FormatException('file Word non riconosciuto');
  }
  final report = WordReport();
  final doc = switch (kind) {
    WordKind.docx => parseDocx(bytes, report),
    WordKind.doc => parseDoc(bytes, report),
    WordKind.rtf => parseRtf(bytes, report),
  };
  final pdf = WordPdfBuilder(doc, report).build();
  _verify(pdf, report);
  report.sourceWords.clear();
  return WordResult(pdf, report);
}

/// Controllo di affidabilita': le parole del file ci sono tutte nel PDF? Si
/// legge il testo del PDF prodotto e lo si confronta con quello del file
/// (parola per parola, senza maiuscole e punteggiatura).
void _verify(Uint8List pdf, WordReport report) {
  final source = <String, int>{};
  for (final w in report.sourceWords) {
    source[w] = (source[w] ?? 0) + 1;
  }
  final found = <String, int>{};
  try {
    final d = PdfDocument.open(pdf);
    for (var i = 0; i < d.pageCount; i++) {
      final text = PdfTextExtractor.extract(d, i).text;
      for (final m in RegExp(r'\S+').allMatches(text)) {
        final w = normalizeWord(m[0]!);
        if (w.isNotEmpty) found[w] = (found[w] ?? 0) + 1;
      }
    }
  } catch (e) {
    report.notes.add('controllo del testo non riuscito: $e');
    report.wordsPlaced = report.words;
    return;
  }
  var matched = 0;
  source.forEach((w, n) => matched += math.min(n, found[w] ?? 0));
  report.wordsPlaced = matched;
}

/// [wordBytesToPdf] fuori dal filo dell'interfaccia.
Future<WordResult> wordBytesToPdfAsync(Uint8List bytes) =>
    compute(wordBytesToPdf, bytes);
