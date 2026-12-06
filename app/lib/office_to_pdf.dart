import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Riconoscimento dei file Office dai primi byte. La conversione in PDF la fa
/// DartPDF Convertitore (LibreOffice): vedi office_convert.dart.

/// Il tipo di file Word riconosciuto.
enum WordKind { docx, doc, rtf }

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
