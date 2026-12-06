import 'dart:convert' show latin1, utf8;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';

/// Apertura dei file Word: `.docx`, `.doc` (formato binario 97-2003) e RTF
/// diventano un PDF di solo testo con la formattazione di base (grassetto,
/// corsivo, colore, titoli, elenchi, allineamento). Tabelle, immagini e
/// impaginazione originale non vengono riprodotte.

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

/// Converte [bytes] (un file Word) in PDF. Lancia [FormatException] se il
/// file non e' leggibile.
Uint8List wordBytesToPdf(Uint8List bytes) {
  final kind = sniffWord(bytes);
  if (kind == null) {
    throw const FormatException('file Word non riconosciuto');
  }
  final paragraphs = switch (kind) {
    WordKind.docx => _docxParagraphs(bytes),
    WordKind.doc => _docParagraphs(bytes),
    WordKind.rtf => _rtfParagraphs(bytes),
  };
  return _layoutPdf(paragraphs);
}

/// [wordBytesToPdf] fuori dal filo dell'interfaccia.
Future<Uint8List> wordBytesToPdfAsync(Uint8List bytes) =>
    compute(wordBytesToPdf, bytes);

// ---------------------------------------------------------------------------
// Modello

class _Run {
  const _Run(this.text,
      {this.bold = false, this.italic = false, this.color = 0, this.size});
  final String text;
  final bool bold;
  final bool italic;
  final int color;
  final double? size;
}

class _Para {
  _Para(this.runs,
      {this.size,
      this.bold = false,
      this.bullet = false,
      this.align = 0,
      this.pageBreakBefore = false});
  final List<_Run> runs;

  /// Corpo del paragrafo (titoli); null = quello di ogni run (11 pt).
  final double? size;
  final bool bold;
  final bool bullet;

  /// 0 sinistra, 1 centro, 2 destra.
  final int align;
  final bool pageBreakBefore;
}

const double _kBodySize = 11;

// ---------------------------------------------------------------------------
// WinAnsi

const Map<int, int> _winAnsi = {
  0x20AC: 0x80,
  0x201A: 0x82,
  0x0192: 0x83,
  0x201E: 0x84,
  0x2026: 0x85,
  0x2020: 0x86,
  0x2021: 0x87,
  0x02C6: 0x88,
  0x2030: 0x89,
  0x0160: 0x8A,
  0x2039: 0x8B,
  0x0152: 0x8C,
  0x017D: 0x8E,
  0x2018: 0x91,
  0x2019: 0x92,
  0x201C: 0x93,
  0x201D: 0x94,
  0x2022: 0x95,
  0x2013: 0x96,
  0x2014: 0x97,
  0x02DC: 0x98,
  0x2122: 0x99,
  0x0161: 0x9A,
  0x203A: 0x9B,
  0x0153: 0x9C,
  0x017E: 0x9E,
  0x0178: 0x9F,
};

final Map<int, int> _fromWinAnsi = {
  for (final e in _winAnsi.entries) e.value: e.key,
};

/// Testo Unicode nei codici WinAnsi dei font standard (tutto <= 0xFF).
String _toWinAnsi(String text) {
  final out = StringBuffer();
  for (final r in text.runes) {
    if (r == 0x09) {
      out.write('    ');
    } else if (r == 0xA0) {
      out.write(' ');
    } else if (r >= 0x20 && r < 0x7F || r >= 0xA1 && r <= 0xFF) {
      out.writeCharCode(r);
    } else if (_winAnsi[r] case final code?) {
      out.writeCharCode(code);
    } else if (r == 0x2010 || r == 0x2011 || r == 0x2212) {
      out.write('-');
    } else if (r == 0x2009 || r == 0x2002 || r == 0x2003 || r == 0x202F) {
      out.write(' ');
    } else if (r >= 0x80 && r < 0xA0 || r < 0x20 || r == 0x7F || r == 0xFEFF) {
      // controllo: si scarta
    } else {
      out.write('?');
    }
  }
  return out.toString();
}

String _decodeCp1252(Uint8List bytes, int start, int end) {
  final out = StringBuffer();
  for (var i = start; i < end && i < bytes.length; i++) {
    final b = bytes[i];
    out.writeCharCode(b >= 0x80 && b < 0xA0 ? (_fromWinAnsi[b] ?? 0x20) : b);
  }
  return out.toString();
}

// ---------------------------------------------------------------------------
// .docx

String _xmlDecode(String s) => s.replaceAllMapped(
      RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);'),
      (m) {
        final e = m[1]!;
        switch (e) {
          case 'amp':
            return '&';
          case 'lt':
            return '<';
          case 'gt':
            return '>';
          case 'quot':
            return '"';
          case 'apos':
            return "'";
        }
        final code = e.startsWith('#x')
            ? int.tryParse(e.substring(2), radix: 16)
            : int.tryParse(e.substring(1));
        return code == null || code <= 0 || code > 0x10FFFF
            ? ''
            : String.fromCharCode(code);
      },
    );

bool _flagOn(String props, String tag) {
  final m = RegExp('<w:$tag(?:\\s+([^>]*?))?/?>').firstMatch(props);
  if (m == null) return false;
  final attrs = m[1] ?? '';
  final val = RegExp(r'w:val="([^"]*)"').firstMatch(attrs)?[1];
  return val == null || !(val == '0' || val == 'false' || val == 'off');
}

List<_Para> _docxParagraphs(Uint8List bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('file .docx non valido');
  }
  final file = archive.findFile('word/document.xml');
  if (file == null) throw const FormatException('file .docx senza testo');
  final decoded =
      utf8.decode(file.content as List<int>, allowMalformed: true);

  final out = <_Para>[];
  final token = RegExp(
    r'<w:tr(?:\s[^>]*)?>|</w:tr>|</w:tc>|<w:p(?:\s[^>]*[^/])?>(.*?)</w:p>|<w:p\s*/>',
    dotAll: true,
  );
  var inRow = false;
  var rowRuns = <_Run>[];
  for (final m in token.allMatches(decoded)) {
    final whole = m[0]!;
    if (whole.startsWith('<w:tr')) {
      inRow = true;
      rowRuns = <_Run>[];
      continue;
    }
    if (whole == '</w:tr>') {
      if (rowRuns.isNotEmpty) out.add(_Para(rowRuns));
      inRow = false;
      continue;
    }
    if (whole == '</w:tc>') {
      if (inRow) rowRuns.add(const _Run('     '));
      continue;
    }
    if (m[1] == null) {
      if (!inRow) out.add(_Para(const []));
      continue;
    }
    final body = m[1]!;
    final ppr = RegExp(r'<w:pPr>(.*?)</w:pPr>', dotAll: true)
            .firstMatch(body)?[1] ??
        '';
    final style = RegExp(r'<w:pStyle\s+w:val="([^"]*)"').firstMatch(ppr)?[1];
    final jc = RegExp(r'<w:jc\s+w:val="([^"]*)"').firstMatch(ppr)?[1];
    final bullet = ppr.contains('<w:numPr>');
    double? size;
    var bold = false;
    if (style != null) {
      final s = style.toLowerCase();
      final h = RegExp(r'^(?:heading|titolo)\s*(\d)').firstMatch(s);
      if (h != null) {
        const sizes = [20.0, 16.0, 14.0, 12.5];
        size = sizes[math.min(math.max(int.parse(h[1]!), 1), 4) - 1];
        bold = true;
      } else if (s == 'title' || s == 'titolo' || s == 'subtitle') {
        size = 20;
        bold = true;
      }
    }
    final runs = <_Run>[];
    var pageBreak = false;
    final runRe = RegExp(r'<w:r(?:\s[^>]*[^/])?>(.*?)</w:r>', dotAll: true);
    for (final r in runRe.allMatches(body)) {
      final rbody = r[1]!;
      final rpr = RegExp(r'<w:rPr>(.*?)</w:rPr>', dotAll: true)
              .firstMatch(rbody)?[1] ??
          '';
      final colorHex = RegExp(r'<w:color\s+w:val="([0-9a-fA-F]{6})"')
          .firstMatch(rpr)?[1];
      final half = int.tryParse(
          RegExp(r'<w:sz\s+w:val="(\d+)"').firstMatch(rpr)?[1] ?? '');
      final run = (
        bold: _flagOn(rpr, 'b'),
        italic: _flagOn(rpr, 'i'),
        color: colorHex == null ? 0 : int.parse(colorHex, radix: 16),
        size: half == null ? null : (half / 2).clamp(5.0, 72.0).toDouble(),
      );
      final text = StringBuffer();
      void flush() {
        if (text.isEmpty) return;
        runs.add(_Run(_xmlDecode(text.toString()),
            bold: run.bold,
            italic: run.italic,
            color: run.color,
            size: run.size));
        text.clear();
      }

      final content = RegExp(
        r'<w:t(?:\s[^>]*[^/])?>(.*?)</w:t>|<w:tab\s*/>|<w:br\b([^>]*)/?>|<w:cr\s*/>',
        dotAll: true,
      );
      for (final c in content.allMatches(rbody)) {
        final w = c[0]!;
        if (c[1] != null) {
          text.write(c[1]);
        } else if (w.startsWith('<w:tab')) {
          text.write('\t');
        } else if (w.startsWith('<w:br') && (c[2] ?? '').contains('page')) {
          flush();
          pageBreak = true;
        } else if (w.startsWith('<w:br') || w.startsWith('<w:cr')) {
          text.write('\n');
        }
      }
      flush();
    }
    if (inRow) {
      if (rowRuns.isNotEmpty && runs.isNotEmpty && rowRuns.last.text != '     ') {
        rowRuns.add(const _Run(' '));
      }
      rowRuns.addAll(runs);
      continue;
    }
    out.add(_Para(runs,
        size: size,
        bold: bold,
        bullet: bullet,
        align: switch (jc) { 'center' => 1, 'right' || 'end' => 2, _ => 0 },
        pageBreakBefore: pageBreak));
  }
  if (out.every((p) => p.runs.isEmpty)) {
    throw const FormatException('il documento non contiene testo');
  }
  return out;
}

// ---------------------------------------------------------------------------
// .doc (contenitore OLE + flusso WordDocument)

class _Cfb {
  _Cfb(this.b) {
    if (b.length < 512) throw const FormatException('file .doc non valido');
    sector = 1 << _u16(0x1E);
    mini = 1 << _u16(0x20);
    cutoff = _u32(0x38);
    final fat = <int>[];
    final difat = <int>[
      for (var i = 0; i < 109; i++) _u32(0x4C + i * 4),
    ];
    var next = _u32(0x44);
    final nDifat = _u32(0x48);
    for (var i = 0; i < nDifat && next < 0xFFFFFFF0; i++) {
      final off = _off(next);
      for (var j = 0; j < sector ~/ 4 - 1; j++) {
        difat.add(_u32(off + j * 4));
      }
      next = _u32(off + sector - 4);
    }
    for (final s in difat) {
      if (s >= 0xFFFFFFF0) continue;
      final off = _off(s);
      if (off + sector > b.length) continue;
      for (var j = 0; j < sector ~/ 4; j++) {
        fat.add(_u32(off + j * 4));
      }
    }
    this.fat = fat;
    final dir = _chain(_u32(0x30));
    for (var o = 0; o + 128 <= dir.length; o += 128) {
      final len = dir[o + 0x40] | dir[o + 0x41] << 8;
      if (len < 2) continue;
      final name = String.fromCharCodes([
        for (var i = 0; i < len - 2; i += 2) dir[o + i] | dir[o + i + 1] << 8,
      ]);
      final type = dir[o + 0x42];
      final start = _rd32(dir, o + 0x74);
      final size = _rd32(dir, o + 0x78);
      entries[name] = (start: start, size: size);
      if (type == 5) root = (start: start, size: size);
    }
    final mf = _u32(0x3C);
    if (mf < 0xFFFFFFF0) {
      final m = _chain(mf);
      miniFat = [for (var i = 0; i + 4 <= m.length; i += 4) _rd32(m, i)];
    }
  }

  final Uint8List b;
  late final int sector;
  late final int mini;
  late final int cutoff;
  late final List<int> fat;
  List<int> miniFat = const [];
  final Map<String, ({int start, int size})> entries = {};
  ({int start, int size})? root;
  Uint8List? _miniStream;

  int _u16(int o) => b[o] | b[o + 1] << 8;
  int _u32(int o) => _rd32(b, o);
  static int _rd32(List<int> d, int o) =>
      (d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24) & 0xFFFFFFFF;
  int _off(int s) => (s + 1) * sector;

  Uint8List _chain(int start) {
    final out = BytesBuilder(copy: false);
    var s = start;
    for (var n = 0; s < 0xFFFFFFF0 && n < 4000000; n++) {
      final o = _off(s);
      if (o + sector > b.length) {
        if (o < b.length) out.add(b.sublist(o));
        break;
      }
      out.add(Uint8List.sublistView(b, o, o + sector));
      if (s >= fat.length) break;
      s = fat[s];
    }
    return out.takeBytes();
  }

  Uint8List? stream(String name) {
    final e = entries[name];
    if (e == null) return null;
    if (e.size < cutoff) {
      _miniStream ??= root == null ? Uint8List(0) : _chain(root!.start);
      final ms = _miniStream!;
      final out = BytesBuilder(copy: false);
      var s = e.start;
      for (var n = 0; s < 0xFFFFFFF0 && n < 1000000; n++) {
        final o = s * mini;
        if (o + mini > ms.length) break;
        out.add(Uint8List.sublistView(ms, o, o + mini));
        if (s >= miniFat.length) break;
        s = miniFat[s];
      }
      final all = out.takeBytes();
      return Uint8List.sublistView(all, 0, math.min(e.size, all.length));
    }
    final all = _chain(e.start);
    return Uint8List.sublistView(all, 0, math.min(e.size, all.length));
  }
}

List<_Para> _docParagraphs(Uint8List bytes) {
  final cfb = _Cfb(bytes);
  final word = cfb.stream('WordDocument');
  if (word == null || word.length < 0x200) {
    throw const FormatException('file .doc senza testo');
  }
  int u16(int o) => word[o] | word[o + 1] << 8;
  int u32(int o) =>
      (word[o] | word[o + 1] << 8 | word[o + 2] << 16 | word[o + 3] << 24) &
      0xFFFFFFFF;
  if (u16(0) != 0xA5EC) throw const FormatException('file .doc non valido');
  final flags = u16(0x0A);
  if (flags & 0x0100 != 0) {
    throw const FormatException('il file .doc e\' protetto da password');
  }
  final nFib = u16(2);
  var raw = '';
  if (nFib >= 0xC1) {
    final table = cfb.stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
    if (table != null && word.length > 0x1AA) {
      final ccpText = u32(0x4C);
      final fcClx = u32(0x1A2);
      final lcbClx = u32(0x1A6);
      raw = _docPieces(word, table, fcClx, lcbClx, ccpText);
    }
  }
  if (raw.isEmpty) {
    // Word 6/95, o tabella dei pezzi illeggibile: testo a 8 bit continuo.
    final fcMin = u32(0x18);
    final fcMac = u32(0x1C);
    if (fcMac > fcMin && fcMin < word.length) {
      raw = _decodeCp1252(word, fcMin, math.min(fcMac, word.length));
    }
  }
  if (raw.trim().isEmpty) {
    throw const FormatException('il documento non contiene testo');
  }
  return _docTextToParagraphs(raw);
}

String _docPieces(
    Uint8List word, Uint8List table, int fcClx, int lcbClx, int ccpText) {
  if (fcClx + lcbClx > table.length || lcbClx < 5) return '';
  int u32(Uint8List d, int o) =>
      (d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24) & 0xFFFFFFFF;
  var p = fcClx;
  final end = fcClx + lcbClx;
  while (p < end && table[p] == 0x01) {
    final cb = table[p + 1] | table[p + 2] << 8;
    p += 3 + cb;
  }
  if (p >= end || table[p] != 0x02) return '';
  final lcb = u32(table, p + 1);
  final plc = p + 5;
  final n = (lcb - 4) ~/ 12;
  if (n <= 0 || plc + lcb > table.length) return '';
  final out = StringBuffer();
  for (var i = 0; i < n; i++) {
    final cpStart = u32(table, plc + i * 4);
    var cpEnd = u32(table, plc + (i + 1) * 4);
    if (cpStart >= ccpText) break;
    if (cpEnd > ccpText) cpEnd = ccpText;
    final count = cpEnd - cpStart;
    if (count <= 0) continue;
    final pcd = plc + (n + 1) * 4 + i * 8;
    final fc = u32(table, pcd + 2);
    if (fc & 0x40000000 != 0) {
      final off = (fc & 0x3FFFFFFF) ~/ 2;
      out.write(_decodeCp1252(word, off, math.min(off + count, word.length)));
    } else {
      final off = fc;
      for (var j = 0; j < count; j++) {
        final o = off + j * 2;
        if (o + 1 >= word.length) break;
        out.writeCharCode(word[o] | word[o + 1] << 8);
      }
    }
  }
  return out.toString();
}

List<_Para> _docTextToParagraphs(String raw) {
  // Campi: si tiene il risultato (dopo 0x14), non il codice (0x13..0x14).
  final text = StringBuffer();
  final inCode = <bool>[];
  for (final r in raw.runes) {
    switch (r) {
      case 0x13:
        inCode.add(true);
      case 0x14:
        if (inCode.isNotEmpty) inCode[inCode.length - 1] = false;
      case 0x15:
        if (inCode.isNotEmpty) inCode.removeLast();
      default:
        if (inCode.any((c) => c)) continue;
        text.writeCharCode(r);
    }
  }
  final out = <_Para>[];
  var pageBreak = false;
  for (var line in text.toString().split(RegExp('[\r\u000B]'))) {
    line = line
        .replaceAll('\u0007', '\t')
        .replaceAll('\u001E', '-')
        .replaceAll(RegExp('[\u0001\u0008\u001F]'), '');
    if (line.contains('\u000C')) {
      final parts = line.split('\u000C');
      for (var i = 0; i < parts.length; i++) {
        if (i > 0) pageBreak = true;
        if (parts[i].trim().isNotEmpty || i == parts.length - 1) {
          out.add(_Para(
              parts[i].trim().isEmpty ? const [] : [_Run(parts[i].trimRight())],
              pageBreakBefore: pageBreak));
          pageBreak = false;
        }
      }
      continue;
    }
    out.add(_Para(line.trim().isEmpty ? const [] : [_Run(line.trimRight())],
        pageBreakBefore: pageBreak));
    pageBreak = false;
  }
  return out;
}

// ---------------------------------------------------------------------------
// RTF

bool _isAlpha(String c) {
  final u = c.codeUnitAt(0) | 0x20;
  return u >= 0x61 && u <= 0x7A;
}

bool _isDigit(String c) {
  final u = c.codeUnitAt(0);
  return u >= 0x30 && u <= 0x39;
}

List<_Para> _rtfParagraphs(Uint8List bytes) {
  final s = latin1.decode(bytes, allowInvalid: true);
  const skipDest = {
    'fonttbl',
    'colortbl',
    'stylesheet',
    'info',
    'pict',
    'header',
    'footer',
    'headerl',
    'headerr',
    'footerl',
    'footerr',
    'object',
    'themedata',
    'colorschememapping',
    'latentstyles',
    'datastore',
    'listtable',
    'listoverridetable',
    'rsidtbl',
    'generator',
    'fldinst',
    'xmlnstbl',
    'fchars',
    'lchars',
  };
  final out = StringBuffer();
  final skipStack = <bool>[];
  var skip = false;
  var uc = 1;
  var pendingSkip = 0;
  var i = 0;
  final n = s.length;
  while (i < n) {
    final c = s[i];
    if (c == '{') {
      skipStack.add(skip);
      i++;
      if (i + 1 < n && s[i] == '\\' && s[i + 1] == '*') skip = true;
    } else if (c == '}') {
      if (skipStack.isNotEmpty) skip = skipStack.removeLast();
      i++;
    } else if (c == '\\') {
      i++;
      if (i >= n) break;
      final d = s[i];
      if (d == '\\' || d == '{' || d == '}') {
        if (!skip && pendingSkip == 0) out.write(d);
        if (pendingSkip > 0) pendingSkip--;
        i++;
      } else if (d == '\'') {
        final hex = i + 3 <= n ? int.tryParse(s.substring(i + 1, i + 3), radix: 16) : null;
        i += 3;
        if (pendingSkip > 0) {
          pendingSkip--;
        } else if (!skip && hex != null) {
          out.write(_decodeCp1252(Uint8List.fromList([hex]), 0, 1));
        }
      } else if (d == '~') {
        if (!skip) out.write(' ');
        i++;
      } else if (d == '-' || d == '_') {
        i++;
      } else if (_isAlpha(d)) {
        var j = i;
        while (j < n && _isAlpha(s[j])) {
          j++;
        }
        final word = s.substring(i, j);
        var k = j;
        if (k < n && (s[k] == '-' || _isDigit(s[k]))) {
          k++;
          while (k < n && _isDigit(s[k])) {
            k++;
          }
        }
        final param = int.tryParse(s.substring(j, k));
        i = k;
        if (i < n && s[i] == ' ') i++;
        if (skipDest.contains(word)) skip = true;
        if (skip) continue;
        switch (word) {
          case 'par':
          case 'sect':
            out.write('\n');
          case 'line':
            out.write('\u000B');
          case 'page':
            out.write('\u000C');
          case 'tab':
          case 'cell':
            out.write('\t');
          case 'row':
            out.write('\n');
          case 'emdash':
            out.write('\u2014');
          case 'endash':
            out.write('\u2013');
          case 'bullet':
            out.write('\u2022');
          case 'lquote':
            out.write('\u2018');
          case 'rquote':
            out.write('\u2019');
          case 'ldblquote':
            out.write('\u201C');
          case 'rdblquote':
            out.write('\u201D');
          case 'uc':
            uc = param ?? 1;
          case 'u':
            if (param != null) {
              out.writeCharCode(param < 0 ? param + 65536 : param);
              pendingSkip = uc;
            }
        }
      } else {
        i++;
      }
    } else if (c == '\r' || c == '\n') {
      i++;
    } else {
      if (pendingSkip > 0) {
        pendingSkip--;
      } else if (!skip) {
        out.write(c);
      }
      i++;
    }
  }
  final text = out.toString();
  if (text.trim().isEmpty) {
    throw const FormatException('il documento non contiene testo');
  }
  final paras = <_Para>[];
  var pageBreak = false;
  for (final line in text.split('\n')) {
    if (line.contains('\u000C')) pageBreak = true;
    final t = line.replaceAll('\u000C', '').replaceAll('\u000B', ' ').trimRight();
    paras.add(_Para(t.isEmpty ? const [] : [_Run(t)], pageBreakBefore: pageBreak));
    pageBreak = false;
  }
  return paras;
}

// ---------------------------------------------------------------------------
// Impaginazione e PDF

class _Seg {
  _Seg(this.text, this.font, this.size, this.color, this.width);
  final String text;
  final PdfStandardFont font;
  final double size;
  final int color;
  final double width;
}

Uint8List _layoutPdf(List<_Para> paragraphs) {
  const page = PdfPageSize.a4;
  const margin = 56.7;
  const usable = 595.28 - 2 * margin;
  const bottom = margin;
  final pages = <ContentWriter>[ContentWriter()];
  final usedFonts = <PdfStandardFont>{};
  var y = page.height - margin;

  ContentWriter cur() => pages.last;
  void newPage() {
    pages.add(ContentWriter());
    y = page.height - margin;
  }

  PdfStandardFont fontFor(bool bold, bool italic) => PdfStandardFont.styled(
      PdfStandardFontFamily.sans,
      bold: bold,
      italic: italic);

  for (final para in paragraphs) {
    if (para.pageBreakBefore && y < page.height - margin - 1) newPage();
    if (para.runs.isEmpty || para.runs.every((r) => r.text.trim().isEmpty)) {
      y -= _kBodySize * 1.0;
      if (y < bottom) newPage();
      continue;
    }
    final indent = para.bullet ? 18.0 : 0.0;
    final avail = usable - indent;
    // Parole con il loro stile.
    final words = <_Seg>[];
    if (para.bullet) {
      final f = fontFor(false, false);
      final bw = f.measure(_toWinAnsi('\u2022'), _kBodySize);
      words.add(_Seg(_toWinAnsi('\u2022'), f, _kBodySize, 0, bw));
    }
    var maxSize = para.size ?? _kBodySize;
    for (final run in para.runs) {
      final size = para.size ?? run.size ?? _kBodySize;
      maxSize = math.max(maxSize, size);
      final font = fontFor(run.bold || para.bold, run.italic);
      final text = _toWinAnsi(run.text);
      for (final m in RegExp(r'\s+|\S+').allMatches(text)) {
        final w = m[0]!;
        final isSpace = w.trim().isEmpty;
        words.add(_Seg(isSpace ? ' ' : w, font, size, run.color,
            font.measure(isSpace ? ' ' : w, size)));
      }
    }
    // Righe.
    final lines = <List<_Seg>>[];
    var line = <_Seg>[];
    var lineW = 0.0;
    final bulletSeg = para.bullet ? words.removeAt(0) : null;
    for (final w in words) {
      final isSpace = w.text == ' ';
      if (isSpace && line.isEmpty) continue;
      if (!isSpace && line.isNotEmpty && lineW + w.width > avail) {
        while (line.isNotEmpty && line.last.text == ' ') {
          lineW -= line.last.width;
          line.removeLast();
        }
        lines.add(line);
        line = <_Seg>[];
        lineW = 0;
      }
      if (!isSpace && w.width > avail) {
        // Parola piu' larga della riga: si spezza.
        var rest = w.text;
        while (rest.isNotEmpty) {
          var cut = rest.length;
          while (cut > 1 && w.font.measure(rest.substring(0, cut), w.size) > avail) {
            cut--;
          }
          final part = rest.substring(0, cut);
          if (line.isNotEmpty) {
            lines.add(line);
            line = <_Seg>[];
          }
          line.add(_Seg(part, w.font, w.size, w.color,
              w.font.measure(part, w.size)));
          lineW = w.font.measure(part, w.size);
          rest = rest.substring(cut);
          if (rest.isNotEmpty) {
            lines.add(line);
            line = <_Seg>[];
            lineW = 0;
          }
        }
        continue;
      }
      line.add(w);
      lineW += w.width;
    }
    while (line.isNotEmpty && line.last.text == ' ') {
      line.removeLast();
    }
    if (line.isNotEmpty) lines.add(line);
    final leading = maxSize * 1.25;
    if (para.size != null && y < page.height - margin - 1) y -= maxSize * 0.5;
    for (var li = 0; li < lines.length; li++) {
      if (y - leading < bottom) newPage();
      y -= leading;
      final segs = lines[li];
      var width = 0.0;
      for (final s in segs) {
        width += s.width;
      }
      var x = margin + indent;
      if (para.align == 1) {
        x += (avail - width) / 2;
      } else if (para.align == 2) {
        x += avail - width;
      }
      if (li == 0 && bulletSeg != null) {
        usedFonts.add(bulletSeg.font);
        cur()
          ..beginText()
          ..font(bulletSeg.font.resourceName, bulletSeg.size)
          ..fillColor(0)
          ..textAt(margin + 4, y)
          ..showText(bulletSeg.text)
          ..endText();
      }
      for (final s in segs) {
        if (s.text != ' ') {
          usedFonts.add(s.font);
          cur()
            ..beginText()
            ..font(s.font.resourceName, s.size)
            ..fillColor(s.color)
            ..textAt(x, y)
            ..showText(s.text)
            ..endText();
        }
        x += s.width;
      }
    }
    y -= maxSize * 0.45;
  }

  final builder = CosDocumentBuilder();
  final pagesDict = CosDictionary({'Type': const CosName('Pages')});
  final pagesRef = builder.add(pagesDict);
  final fontDict = CosDictionary();
  for (final f in usedFonts) {
    fontDict[f.resourceName] = builder.add(CosDictionary({
      'Type': const CosName('Font'),
      'Subtype': const CosName('Type1'),
      'BaseFont': CosName(f.baseFont),
      'Encoding': const CosName('WinAnsiEncoding'),
    }));
  }
  final fontsRef = builder.add(fontDict);
  final kids = <CosReference>[];
  for (final w in pages) {
    final content = w.takeBytes();
    final contentRef = builder.add(CosStream(
        CosDictionary({'Length': CosInteger(content.length)}), content));
    kids.add(builder.add(CosDictionary({
      'Type': const CosName('Page'),
      'Parent': pagesRef,
      'MediaBox': CosArray([
        const CosInteger(0),
        const CosInteger(0),
        CosReal(page.width),
        CosReal(page.height),
      ]),
      'Resources': CosDictionary({'Font': fontsRef}),
      'Contents': contentRef,
    })));
  }
  pagesDict['Kids'] = CosArray([...kids]);
  pagesDict['Count'] = CosInteger(kids.length);
  final catalogRef = builder.add(CosDictionary({
    'Type': const CosName('Catalog'),
    'Pages': pagesRef,
  }));
  return builder.build(root: catalogRef);
}
