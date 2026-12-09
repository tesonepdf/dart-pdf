import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';

import '../word/word_docx.dart' show normalizeWord;
import '../word/word_layout.dart' show winAnsiWord;
import '../word/word_model.dart';
import 'excel_read.dart';

/// Disegna i fogli di calcolo in un PDF: ogni foglio su una pagina sola, grande
/// quanto il foglio, con i valori delle celle e una griglia sottile. Le celle
/// unite si disegnano unite; il testo lungo va a capo dentro la cella.

const double _size = 10;
const double _maxCol = 240;
const double _minCol = 28;
const double _pad = 4;
const double _lineH = 12;
const double _margin = 14;
const double _maxPage = 14000;

class _ExPage {
  _ExPage(this.width, this.height, this.content);

  final double width;
  final double height;
  final Uint8List content;
}

class _Text {
  _Text(this.paras, this.numeric);

  /// Per ogni capoverso della cella, le sue parole gia' nei codici del PDF.
  final List<List<String>> paras;
  final bool numeric;
}

_Text _prepare(XCell c) {
  final paras = <List<String>>[];
  for (final line in c.text.split('\n')) {
    final words = <String>[];
    for (final w in line.split(RegExp(r'\s+'))) {
      final t = winAnsiWord(w);
      if (t.isNotEmpty) words.add(t);
    }
    paras.add(words);
  }
  return _Text(paras, c.numeric);
}

List<String> _wrap(_Text t, double width, PdfStandardFont font) {
  final lines = <String>[];
  final space = font.measure(' ', _size);
  for (final words in t.paras) {
    var cur = '';
    var curW = 0.0;
    for (final w in words) {
      final ww = font.measure(w, _size);
      if (cur.isNotEmpty && curW + space + ww > width) {
        lines.add(cur);
        cur = '';
        curW = 0;
      }
      if (ww > width && cur.isEmpty) {
        // Parola piu' larga della cella: si spezza.
        var rest = w;
        while (rest.isNotEmpty) {
          var cut = rest.length;
          while (cut > 1 && font.measure(rest.substring(0, cut), _size) > width) {
            cut--;
          }
          final piece = rest.substring(0, cut);
          rest = rest.substring(cut);
          if (rest.isEmpty) {
            cur = piece;
            curW = font.measure(piece, _size);
          } else {
            lines.add(piece);
          }
        }
        continue;
      }
      cur = cur.isEmpty ? w : '$cur $w';
      curW = cur.isEmpty ? 0 : font.measure(cur, _size);
    }
    lines.add(cur);
  }
  return lines.isEmpty ? [''] : lines;
}

_ExPage _drawSheet(XSheet sh, PdfStandardFont font, WordReport report) {
  final nCols = sh.maxCol + 1;
  final nRows = sh.maxRow + 1;

  // Celle unite: quella in alto a sinistra comanda, le altre non si disegnano.
  final mergeAt = <int, (int, int, int, int)>{};
  final covered = <int>{};
  int key(int r, int c) => r * 1000003 + c;
  for (final m in sh.merges) {
    final (r1, c1, r2, c2) = m;
    if (r2 < r1 || c2 < c1) continue;
    mergeAt[key(r1, c1)] = m;
    for (var r = r1; r <= r2; r++) {
      for (var c = c1; c <= c2; c++) {
        if (r != r1 || c != c1) covered.add(key(r, c));
      }
    }
  }

  final data = <int, _Text>{};
  sh.rows.forEach((r, cols) {
    cols.forEach((c, cell) {
      if (covered.contains(key(r, c))) return;
      data[key(r, c)] = _prepare(cell);
      for (final tok in RegExp(r'\S+').allMatches(cell.text)) {
        final w = normalizeWord(tok[0]!);
        if (w.isEmpty) continue;
        report.words++;
        for (final u in w.codeUnits) {
          report.chars++;
          report.sourceChars[u] = (report.sourceChars[u] ?? 0) + 1;
        }
      }
    });
  });

  // Larghezza delle colonne: quanto serve al testo piu' largo, entro un limite.
  final colW = List<double>.filled(nCols, 0);
  data.forEach((k, t) {
    final c = k % 1000003;
    final m = mergeAt[k];
    if (m != null && m.$4 > m.$2) return; // le celle unite non decidono
    var w = 0.0;
    for (final words in t.paras) {
      if (words.isEmpty) continue;
      w = math.max(w, font.measure(words.join(' '), _size));
    }
    colW[c] = math.max(colW[c], w + 2 * _pad);
  });
  for (var c = 0; c < nCols; c++) {
    colW[c] = colW[c] == 0 ? 40.0 : colW[c].clamp(_minCol, _maxCol).toDouble();
  }
  final colX = <double>[_margin];
  for (final w in colW) {
    colX.add(colX.last + w);
  }

  double regionW(int c1, int c2) =>
      colX[math.min(c2 + 1, nCols)] - colX[math.min(c1, nCols)];

  // Altezza delle righe: quante righe di testo servono nella cella piu' alta.
  final rowH = List<double>.filled(nRows, 16);
  final wrapped = <int, List<String>>{};
  data.forEach((k, t) {
    final r = k ~/ 1000003;
    final c = k % 1000003;
    final m = mergeAt[k];
    final c2 = m?.$4 ?? c;
    final w = regionW(c, c2) - 2 * _pad;
    final lines = _wrap(t, w, font);
    wrapped[k] = lines;
    if (m == null || m.$3 == m.$1) {
      rowH[r] = math.max(rowH[r], lines.length * _lineH + 4);
    }
  });
  final rowY = <double>[_margin];
  for (final h in rowH) {
    rowY.add(rowY.last + h);
  }

  final totalW = colX.last + _margin;
  final totalH = rowY.last + _margin;
  final scale = math.min(1.0, math.min(_maxPage / totalW, _maxPage / totalH));
  final w = ContentWriter();
  if (scale < 1) w.concatMatrix(scale, 0, 0, scale, 0, 0);
  double py(double top) => totalH - top;

  // Griglia sottile.
  w.save();
  w.strokeColor(0xB0B0B0);
  w.lineWidth(0.4);
  for (var r = 0; r <= nRows; r++) {
    w.moveTo(colX.first, py(rowY[r]));
    w.lineTo(colX.last, py(rowY[r]));
    w.stroke();
  }
  for (var c = 0; c <= nCols; c++) {
    w.moveTo(colX[c], py(rowY.first));
    w.lineTo(colX[c], py(rowY.last));
    w.stroke();
  }
  w.restore();

  // Celle unite: si copre la griglia interna e si traccia il contorno.
  for (final m in mergeAt.values) {
    final (r1, c1, r2, c2) = m;
    if (r1 >= nRows || c1 >= nCols) continue;
    final x = colX[c1];
    final top = rowY[r1];
    final width = regionW(c1, math.min(c2, nCols - 1));
    final height = rowY[math.min(r2 + 1, nRows)] - top;
    w.save();
    w.fillColor(0xFFFFFF);
    w.rect(x, py(top + height), width, height);
    w.fill();
    w.strokeColor(0xB0B0B0);
    w.lineWidth(0.4);
    w.rect(x, py(top + height), width, height);
    w.stroke();
    w.restore();
  }

  // Testo.
  data.forEach((k, t) {
    final r = k ~/ 1000003;
    final c = k % 1000003;
    final m = mergeAt[k];
    final x0 = colX[c];
    final width = regionW(c, m == null ? c : math.min(m.$4, nCols - 1));
    final lines = wrapped[k] ?? const [''];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.isEmpty) continue;
      final lw = font.measure(line, _size);
      final x = t.numeric ? x0 + width - _pad - lw : x0 + _pad;
      final baseTop = rowY[r] + 2 + 9 + i * _lineH;
      w.beginText();
      w.font(font.resourceName, _size);
      w.fillColor(0);
      w.textAt(x, py(baseTop));
      w.showText(line);
      w.endText();
    }
  });

  report.tablesPlaced++;
  return _ExPage(totalW * scale, totalH * scale, w.takeBytes());
}

/// Scrive il PDF dei fogli, uno per pagina.
Uint8List sheetsToPdf(List<XSheet> sheets, WordReport report) {
  final font = PdfStandardFont.styled(PdfStandardFontFamily.sans);
  final pages = [for (final s in sheets) _drawSheet(s, font, report)];

  final builder = CosDocumentBuilder();
  final pagesDict = CosDictionary({'Type': const CosName('Pages')});
  final pagesRef = builder.add(pagesDict);
  final fontRef = builder.add(CosDictionary({
    'Type': const CosName('Font'),
    'Subtype': const CosName('Type1'),
    'BaseFont': CosName(font.baseFont),
    'Encoding': const CosName('WinAnsiEncoding'),
  }));
  final fontDict = builder.add(CosDictionary({font.resourceName: fontRef}));
  final kids = <CosReference>[];
  for (final p in pages) {
    final content = builder.add(CosStream(
        CosDictionary({'Length': CosInteger(p.content.length)}), p.content));
    kids.add(builder.add(CosDictionary({
      'Type': const CosName('Page'),
      'Parent': pagesRef,
      'MediaBox': CosArray([
        const CosInteger(0),
        const CosInteger(0),
        CosReal(p.width),
        CosReal(p.height),
      ]),
      'Resources': CosDictionary({'Font': fontDict}),
      'Contents': content,
    })));
  }
  pagesDict['Kids'] = CosArray([...kids]);
  pagesDict['Count'] = CosInteger(kids.length);
  final catalog = builder.add(CosDictionary({
    'Type': const CosName('Catalog'),
    'Pages': pagesRef,
  }));
  return builder.build(root: catalog);
}
