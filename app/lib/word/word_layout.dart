import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';

import 'word_docx.dart' show pageToken, pagesToken;
import 'word_model.dart';

/// Impaginazione di un [WDoc] e scrittura del PDF: paragrafi con rientri,
/// interlinea, elenchi, tabulazioni e giustificazione; tabelle con bordi,
/// celle unite e sfondi; immagini; intestazione e piede con numero di pagina.

const Map<int, int> _winAnsi = {
  0x20AC: 0x80, 0x201A: 0x82, 0x0192: 0x83, 0x201E: 0x84, 0x2026: 0x85, //
  0x2020: 0x86, 0x2021: 0x87, 0x02C6: 0x88, 0x2030: 0x89, 0x0160: 0x8A,
  0x2039: 0x8B, 0x0152: 0x8C, 0x017D: 0x8E, 0x2018: 0x91, 0x2019: 0x92,
  0x201C: 0x93, 0x201D: 0x94, 0x2022: 0x95, 0x2013: 0x96, 0x2014: 0x97,
  0x02DC: 0x98, 0x2122: 0x99, 0x0161: 0x9A, 0x203A: 0x9B, 0x0153: 0x9C,
  0x017E: 0x9E, 0x0178: 0x9F,
};

/// Testo di una parola nei codici WinAnsi dei caratteri standard del PDF.
String winAnsiWord(String t) {
  final out = StringBuffer();
  for (final r in t.runes) {
    if (r == 0xA0) {
      out.write(' ');
    } else if (r >= 0x21 && r < 0x7F || r >= 0xA1 && r <= 0xFF) {
      if (r == 0xAD) continue;
      out.writeCharCode(r);
    } else if (_winAnsi[r] case final code?) {
      out.writeCharCode(code);
    } else if (r == 0x2010 || r == 0x2011 || r == 0x2212) {
      out.write('-');
    } else if (r == 0x2192) {
      out.write('->');
    } else if (r == 0x2265) {
      out.write('>=');
    } else if (r == 0x2264) {
      out.write('<=');
    } else if (r == 0x2116) {
      out.write('No');
    } else if (r == 0x2713 || r == 0x2714) {
      out.write('v');
    } else if (r == 0x20 || r < 0x20 || r == 0x7F || r == 0xFEFF || r == 0x200B) {
      // spazio o controllo: niente
    } else if (r >= 0x80 && r < 0xA0) {
      // controllo C1: niente
    } else {
      out.write('?');
    }
  }
  return out.toString();
}

class _Seg {
  _Seg(this.kind, this.text, this.font, this.size, this.color, this.x, this.w,
      {this.underline = false, this.strike = false});

  /// 0 testo, 1 casella vuota, 2 casella spuntata, 3 casella con croce,
  /// 5 salto di tabulazione (non si disegna).
  final int kind;
  final String text;
  final PdfStandardFont font;
  final double size;
  final int color;
  double x;
  final double w;
  final bool underline;
  final bool strike;

  bool get isSpace => kind == 5 || (kind == 0 && text.trim().isEmpty);
}

class _Line {
  _Line(this.segs, this.height, this.baseline, this.words,
      {this.imageBytes, this.imageW = 0, this.imageH = 0, this.imageX = 0});

  final List<_Seg> segs;
  final double height;
  final double baseline;
  final int words;
  final Uint8List? imageBytes;
  final double imageW;
  final double imageH;
  final double imageX;
}

class _PL {
  _PL(this.lines, this.before, this.after, this.shade, this.left, this.right);

  final List<_Line> lines;
  final double before;
  final double after;
  final int? shade;
  final double left;
  final double right;

  double get height => before + lines.fold<double>(0, (a, l) => a + l.height) + after;
}

class _Tok {
  _Tok(this.kind, this.text, this.w, this.font, this.size, this.color,
      this.underline, this.strike);

  /// 0 parola, 1 spazio, 2 tabulazione, 3 a capo, 4 casella.
  final int kind;
  final String text;
  final double w;
  final PdfStandardFont font;
  final double size;
  final int color;
  final bool underline;
  final bool strike;
}

class _PageData {
  _PageData() : w = ContentWriter();

  final ContentWriter w;
  final Set<PdfStandardFont> fonts = {};
  final Map<String, Uint8List> images = {};

  String imageName(Uint8List bytes) {
    for (final e in images.entries) {
      if (identical(e.value, bytes)) return e.key;
    }
    final name = 'Im${images.length + 1}';
    images[name] = bytes;
    return name;
  }
}

class _CellL {
  _CellL(this.cell, this.x, this.w, this.contentH, this.colStart);

  final WCell cell;
  final double x;
  final double w;
  final double contentH;
  final int colStart;
  bool continues = false;
}

class _RowL {
  _RowL(this.cells, this.h);

  final List<_CellL> cells;
  final double h;
}

class _TL {
  _TL(this.rows);

  final List<_RowL> rows;

  double get height => rows.fold<double>(0, (a, r) => a + r.h);
}

final RegExp _tokRe = RegExp('\n|\t|[ \r]+|[\u2610\u2611\u2612]|[^ \t\r\n\u2610\u2611\u2612]+');

class WordPdfBuilder {
  WordPdfBuilder(this.doc, this.report) : s = doc.section {
    contentW = math.max(100.0, s.width - s.left - s.right);
  }

  final WDoc doc;
  final WordReport report;
  final WSection s;
  late final double contentW;

  final List<_PageData> _pages = [];
  late _PageData _cur;
  double _y = 0;
  double _top = 0;
  double _bottom = 0;
  bool _atTop = true;
  final Map<Uint8List, PdfEmbeddableImage?> _decoded = Map.identity();

  PdfEmbeddableImage? _decode(Uint8List bytes) {
    if (_decoded.containsKey(bytes)) return _decoded[bytes];
    PdfEmbeddableImage? img;
    try {
      img = PdfEmbeddableImage.decode(bytes);
    } catch (_) {
      img = null;
    }
    return _decoded[bytes] = img;
  }

  PdfStandardFont _font(WRun r) {
    final f = r.family ?? doc.defaultFamily;
    final fam = switch (f) {
      WFamily.sans => PdfStandardFontFamily.sans,
      WFamily.serif => PdfStandardFontFamily.serif,
      WFamily.mono => PdfStandardFontFamily.mono,
    };
    return PdfStandardFont.styled(fam, bold: r.bold, italic: r.italic);
  }

  // ---------------------------------------------------------------- paragrafi

  List<_Tok> _tokenize(WPara p, int page, int pages) {
    final toks = <_Tok>[];
    for (final r in p.runs) {
      final size = r.size ?? doc.defaultSize;
      final font = _font(r);
      final text =
          r.text.replaceAll(pageToken, '$page').replaceAll(pagesToken, '$pages');
      for (final m in _tokRe.allMatches(text)) {
        final t = m[0]!;
        if (t == '\n') {
          toks.add(_Tok(3, '', 0, font, size, r.color, false, false));
        } else if (t == '\t') {
          toks.add(_Tok(2, '', 0, font, size, r.color, false, false));
        } else if (t.trim().isEmpty && t != '\u00A0') {
          toks.add(_Tok(1, ' ', font.measure(' ', size) * t.length, font, size,
              r.color, r.underline, r.strike));
        } else if (t == '\u2610' || t == '\u2611' || t == '\u2612') {
          toks.add(_Tok(4, t, size * 0.95, font, size, r.color, false, false));
        } else {
          final c = winAnsiWord(t);
          if (c.isEmpty) continue;
          toks.add(_Tok(0, c, font.measure(c, size), font, size, r.color,
              r.underline, r.strike));
        }
      }
    }
    return toks;
  }

  _PL _layoutPara(WPara p, double width, int page, int pages) {
    final lines = <_Line>[];
    final baseSize = p.emptySize ?? doc.defaultSize;

    // Segno dell'elenco e inizio del testo.
    _Seg? marker;
    var textLeft = p.left;
    var firstStart = p.left + p.first;
    if (firstStart < 0) firstStart = 0;
    if (p.marker != null) {
      final mr = p.markerRun ?? const WRun('');
      final msize = mr.size ?? doc.defaultSize;
      final mfont = _font(mr);
      final mt = winAnsiWord(p.marker!);
      final mw = mfont.measure(mt, msize);
      final mx = math.max(0.0, p.left + p.first);
      marker = _Seg(0, mt, mfont, msize, mr.color, mx, mw);
      if (p.first >= 0) {
        textLeft = mx + mw + 6;
        firstStart = textLeft;
      } else {
        textLeft = p.left;
        firstStart = math.max(p.left, mx + mw + 4);
      }
    }

    // Immagini: prima del testo, ognuna su una riga.
    final maxImgH = math.max(50.0, _bottom - _top - 4);
    for (final img in p.images) {
      if (_decode(img.bytes) == null) {
        report.imagesSkipped++;
        continue;
      }
      final maxW = math.max(20.0, width - p.left - p.right);
      var w = img.width;
      var h = img.height;
      if (w > maxW) {
        h = h * maxW / w;
        w = maxW;
      }
      if (h > maxImgH) {
        w = w * maxImgH / h;
        h = maxImgH;
      }
      final room = maxW - w;
      final x = p.left +
          switch (p.align) {
            WAlign.center => room / 2,
            WAlign.right => room,
            _ => 0.0,
          };
      lines.add(_Line(const [], h, h, 0,
          imageBytes: img.bytes, imageW: w, imageH: h, imageX: x));
    }

    final limit = math.max(textLeft + 20, width - p.right);
    final toks = _tokenize(p, page, pages);
    var segs = <_Seg>[];
    var lineStart = firstStart;
    var x = firstStart;
    var maxSize = 0.0;
    var words = 0;
    var hasContent = false;
    var first = true;

    void finish(bool last) {
      while (segs.isNotEmpty && segs.last.isSpace) {
        segs.removeLast();
      }
      final size = maxSize > 0 ? maxSize : baseSize;
      final nat = size * 1.15;
      final exact = p.lineExact;
      final h = exact != null
          ? (p.lineAtLeast ? math.max(nat, exact) : exact)
          : nat * p.lineMult;
      final baseline = exact != null && exact < nat ? h * 0.8 : h - size * 0.25;
      final end = segs.isEmpty ? lineStart : segs.last.x + segs.last.w;
      final avail = limit - lineStart;
      final cw = end - lineStart;
      var shift = 0.0;
      if (p.align == WAlign.center) {
        shift = (avail - cw) / 2;
      } else if (p.align == WAlign.right) {
        shift = avail - cw;
      }
      if (shift < 0) shift = 0;
      if (p.align == WAlign.justify && !last && cw > 0 && avail > cw) {
        final gaps = segs.where((g) => g.kind == 0 && g.isSpace).length;
        if (gaps > 0) {
          final extra = (avail - cw) / gaps;
          var acc = 0.0;
          for (final g in segs) {
            g.x += acc;
            if (g.kind == 0 && g.isSpace) acc += extra;
          }
        }
      }
      if (shift > 0) {
        for (final g in segs) {
          g.x += shift;
        }
      }
      lines.add(_Line(segs, h, baseline, words));
      segs = <_Seg>[];
      lineStart = textLeft;
      x = textLeft;
      maxSize = 0;
      words = 0;
      hasContent = false;
      first = false;
    }

    void place(_Tok t, String text, double w, {required bool countWord}) {
      segs.add(_Seg(t.kind == 4 ? (text == '\u2610' ? 1 : (text == '\u2611' ? 2 : 3)) : 0,
          text, t.font, t.size, t.color, x, w,
          underline: t.underline, strike: t.strike));
      x += w;
      maxSize = math.max(maxSize, t.size);
      hasContent = true;
      if (countWord) words++;
    }

    for (final t in toks) {
      switch (t.kind) {
        case 3:
          maxSize = math.max(maxSize, t.size);
          finish(true);
        case 2:
          var next = ((x / 36).floor() + 1) * 36.0;
          for (final tab in p.tabs) {
            if (tab > x + 0.5) {
              next = tab;
              break;
            }
          }
          next = math.min(next, limit);
          segs.add(_Seg(5, '', t.font, t.size, t.color, x, math.max(0.0, next - x)));
          maxSize = math.max(maxSize, t.size);
          x = next;
        case 1:
          if (segs.isEmpty && !first) continue;
          segs.add(_Seg(0, ' ', t.font, t.size, t.color, x, t.w,
              underline: t.underline, strike: t.strike));
          x += t.w;
          maxSize = math.max(maxSize, t.size);
        default:
          if (x + t.w > limit + 0.01 && hasContent) finish(false);
          final room = limit - lineStart;
          if (t.kind == 0 && t.w > room && room > 10) {
            // Parola piu' larga della riga: si spezza.
            var rest = t.text;
            var firstPiece = true;
            while (rest.isNotEmpty) {
              var cut = rest.length;
              while (cut > 1 && t.font.measure(rest.substring(0, cut), t.size) > limit - x) {
                cut--;
              }
              final piece = rest.substring(0, cut);
              place(t, piece, t.font.measure(piece, t.size), countWord: firstPiece);
              firstPiece = false;
              rest = rest.substring(cut);
              if (rest.isNotEmpty) finish(false);
            }
          } else {
            place(t, t.text, t.w, countWord: t.kind == 0);
          }
      }
    }
    final hasText = lines.any((l) => l.imageBytes == null);
    if (segs.isNotEmpty) {
      finish(true);
    } else if (!hasText && p.images.isEmpty) {
      finish(true); // paragrafo vuoto: una riga vuota
    }

    if (marker != null) {
      final textLines = lines.where((l) => l.imageBytes == null);
      if (textLines.isNotEmpty) textLines.first.segs.insert(0, marker);
    }
    return _PL(lines, p.before, p.after, p.shade, p.left, p.right);
  }

  void _drawLine(_PageData pg, _Line line, double x0, double top, double width,
      {required bool count}) {
    final w = pg.w;
    final bytes = line.imageBytes;
    if (bytes != null) {
      final name = pg.imageName(bytes);
      w.save();
      w.concatMatrix(line.imageW, 0, 0, line.imageH, x0 + line.imageX,
          s.height - (top + line.imageH));
      w.drawXObject(name);
      w.restore();
      if (count && top + line.imageH <= s.height + 0.5) report.imagesPlaced++;
      return;
    }
    final base = s.height - (top + line.baseline);
    for (final g in line.segs) {
      final gx = x0 + g.x;
      switch (g.kind) {
        case 0:
          if (g.text.trim().isNotEmpty) {
            w.beginText();
            w.font(g.font.resourceName, g.size);
            w.fillColor(g.color);
            w.textAt(gx, base);
            w.showText(g.text);
            w.endText();
            pg.fonts.add(g.font);
          }
          if (g.underline || g.strike) {
            w.save();
            w.strokeColor(g.color);
            w.lineWidth(math.max(0.4, g.size * 0.055));
            if (g.underline) {
              w.moveTo(gx, base - g.size * 0.14);
              w.lineTo(gx + g.w, base - g.size * 0.14);
              w.stroke();
            }
            if (g.strike) {
              w.moveTo(gx, base + g.size * 0.28);
              w.lineTo(gx + g.w, base + g.size * 0.28);
              w.stroke();
            }
            w.restore();
          }
        case 1:
        case 2:
        case 3:
          final side = g.size * 0.72;
          final bx = gx + g.size * 0.08;
          final by = base - g.size * 0.02;
          w.save();
          w.strokeColor(g.color);
          w.lineWidth(0.7);
          w.rect(bx, by, side, side);
          w.stroke();
          if (g.kind == 2) {
            w.moveTo(bx + side * 0.2, by + side * 0.5);
            w.lineTo(bx + side * 0.42, by + side * 0.2);
            w.lineTo(bx + side * 0.82, by + side * 0.85);
            w.stroke();
          } else if (g.kind == 3) {
            w.moveTo(bx + side * 0.15, by + side * 0.15);
            w.lineTo(bx + side * 0.85, by + side * 0.85);
            w.moveTo(bx + side * 0.15, by + side * 0.85);
            w.lineTo(bx + side * 0.85, by + side * 0.15);
            w.stroke();
          }
          w.restore();
      }
    }
  }

  void _shade(_PageData pg, _PL pl, _Line line, double x0, double top, double width) {
    final c = pl.shade;
    if (c == null) return;
    final w = pg.w;
    w.save();
    w.fillColor(c);
    w.rect(x0 + pl.left, s.height - (top + line.height),
        math.max(0.0, width - pl.left - pl.right), line.height);
    w.fill();
    w.restore();
  }

  /// Altezza dei blocchi in una cella o nell'intestazione; se [pg] c'e', li
  /// disegna (senza spezzarli su piu' pagine).
  double _blocks(List<Object> blocks, double x0, double top, double width,
      _PageData? pg,
      {bool count = false, int page = 1, int pages = 1}) {
    var h = 0.0;
    for (final b in blocks) {
      if (b is WPara) {
        final pl = _layoutPara(b, width, page, pages);
        if (pg != null) {
          var yy = top + h + pl.before;
          for (final line in pl.lines) {
            _shade(pg, pl, line, x0, yy, width);
            _drawLine(pg, line, x0, yy, width, count: count);
            yy += line.height;
          }
        }
        h += pl.height;
      } else if (b is WTable) {
        final tl = _layoutTable(b, width, page, pages);
        if (pg != null) {
          var yy = top + h;
          if (count) report.tablesPlaced++;
          for (final row in tl.rows) {
            _paintRow(row, x0 + b.indent, yy, pg,
                count: count, page: page, pages: pages);
            yy += row.h;
          }
        }
        h += tl.height;
      }
    }
    return h;
  }

  // ------------------------------------------------------------------ tabelle

  _TL _layoutTable(WTable t, double width, int page, int pages) {
    var ncols = t.colWidths.length;
    for (final r in t.rows) {
      final n = r.cells.fold<int>(0, (a, c) => a + c.span);
      if (n > ncols) ncols = n;
    }
    if (ncols == 0) ncols = 1;
    final avail = math.max(40.0, width - t.indent);
    var cols = <double>[...t.colWidths];
    while (cols.length < ncols) {
      cols.add(cols.isEmpty ? avail / ncols : cols.fold<double>(0, (a, b) => a + b) / cols.length);
    }
    var total = cols.fold<double>(0, (a, b) => a + b);
    if (total <= 0) {
      cols = List.filled(ncols, avail / ncols);
      total = avail;
    }
    if (total > avail * 1.001) {
      final f = avail / total;
      cols = [for (final c in cols) c * f];
    }
    final colX = <double>[0];
    for (final c in cols) {
      colX.add(colX.last + c);
    }

    final rows = <_RowL>[];
    for (final row in t.rows) {
      final cells = <_CellL>[];
      var colStart = 0;
      var maxH = 0.0;
      for (final cell in row.cells) {
        final end = math.min(colStart + cell.span, cols.length);
        final x = colX[math.min(colStart, cols.length)];
        final w = colX[end] - x;
        var ch = 0.0;
        if (cell.vmerge != 2 && w > cell.padLeft + cell.padRight + 4) {
          ch = _blocks(cell.blocks, 0, 0, w - cell.padLeft - cell.padRight, null,
              page: page, pages: pages);
        }
        maxH = math.max(maxH, ch + cell.padTop + cell.padBottom);
        cells.add(_CellL(cell, x, w, ch, colStart));
        colStart += cell.span;
      }
      var h = maxH;
      final rh = row.height;
      if (rh != null) h = row.exact ? rh : math.max(h, rh);
      rows.add(_RowL(cells, h));
    }
    // Celle unite in verticale: la continuazione sta nella riga sotto.
    for (var i = 0; i + 1 < rows.length; i++) {
      for (final c in rows[i].cells) {
        if (c.cell.vmerge == 0) continue;
        for (final n in rows[i + 1].cells) {
          if (n.colStart == c.colStart && n.cell.vmerge == 2) c.continues = true;
        }
      }
    }
    return _TL(rows);
  }

  void _line(ContentWriter w, double x1, double y1, double x2, double y2, WBorder b) {
    w.save();
    w.strokeColor(b.color);
    w.lineWidth(b.width);
    w.moveTo(x1, y1);
    w.lineTo(x2, y2);
    w.stroke();
    w.restore();
  }

  void _paintRow(_RowL row, double x0, double top, _PageData pg,
      {required bool count, required int page, required int pages}) {
    final w = pg.w;
    final bottomY = s.height - (top + row.h);
    final topY = s.height - top;
    for (final c in row.cells) {
      final cell = c.cell;
      final cx = x0 + c.x;
      final shade = cell.shade;
      if (shade != null) {
        w.save();
        w.fillColor(shade);
        w.rect(cx, bottomY, c.w, row.h);
        w.fill();
        w.restore();
      }
      if (cell.vmerge != 2) {
        var dy = 0.0;
        final spare = row.h - cell.padTop - cell.padBottom - c.contentH;
        if (cell.vAlign == 1) dy = math.max(0.0, spare / 2);
        if (cell.vAlign == 2) dy = math.max(0.0, spare);
        _blocks(cell.blocks, cx + cell.padLeft, top + cell.padTop + dy,
            c.w - cell.padLeft - cell.padRight, pg,
            count: count, page: page, pages: pages);
      }
      final t = cell.top;
      final b = cell.bottom;
      final l = cell.left;
      final r = cell.right;
      if (t != null && cell.vmerge != 2) _line(w, cx, topY, cx + c.w, topY, t);
      final drawBottom = cell.vmerge == 0 || !c.continues;
      if (b != null && drawBottom) _line(w, cx, bottomY, cx + c.w, bottomY, b);
      if (l != null) _line(w, cx, bottomY, cx, topY, l);
      if (r != null) _line(w, cx + c.w, bottomY, cx + c.w, topY, r);
    }
  }

  // ------------------------------------------------------------------- pagine

  void _newPage() {
    _pages.add(_PageData());
    _cur = _pages.last;
    _y = _top;
    _atTop = true;
  }

  void _flow(List<Object> blocks) {
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      if (b is WPara) {
        final page = _pages.length;
        final pl = _layoutPara(b, contentW, page, page);
        if (b.pageBreakBefore && !_atTop) _newPage();
        if (b.keepNext && i + 1 < blocks.length && !_atTop &&
            _y + pl.height + 30 > _bottom) {
          _newPage();
        }
        final firstH = pl.lines.isEmpty ? 0.0 : pl.lines.first.height;
        if (!_atTop && _y + pl.before + firstH > _bottom) _newPage();
        if (!_atTop) _y += pl.before;
        for (final line in pl.lines) {
          if (_y + line.height > _bottom && !_atTop) _newPage();
          _shade(_cur, pl, line, s.left, _y, contentW);
          _drawLine(_cur, line, s.left, _y, contentW, count: true);
          _y += line.height;
          _atTop = false;
        }
        _y += pl.after;
        if (pl.lines.isNotEmpty) _atTop = false;
      } else if (b is WTable) {
        final page = _pages.length;
        final tl = _layoutTable(b, contentW, page, page);
        report.tablesPlaced++;
        for (final row in tl.rows) {
          if (_y + row.h > _bottom && !_atTop) _newPage();
          _paintRow(row, s.left + b.indent, _y, _cur,
              count: true, page: _pages.length, pages: _pages.length);
          _y += row.h;
          _atTop = false;
        }
      }
    }
  }

  /// Costruisce il PDF.
  Uint8List build() {
    final hH = doc.header.isEmpty
        ? 0.0
        : _blocks(doc.header, 0, 0, contentW, null);
    final fH = doc.footer.isEmpty
        ? 0.0
        : _blocks(doc.footer, 0, 0, contentW, null);
    _top = math.max(s.top, hH > 0 ? s.header + hH + 4 : 0.0);
    _bottom = s.height - math.max(s.bottom, fH > 0 ? s.footer + fH + 4 : 0.0);
    if (_bottom - _top < 100) {
      _top = 36;
      _bottom = s.height - 36;
    }
    _newPage();
    _flow(doc.blocks);

    // Intestazione e piede, con il numero di pagina.
    final total = _pages.length;
    for (var i = 0; i < total; i++) {
      if (doc.header.isNotEmpty) {
        _blocks(doc.header, s.left, s.header, contentW, _pages[i],
            page: i + 1, pages: total);
      }
      if (doc.footer.isNotEmpty) {
        _blocks(doc.footer, s.left, s.height - s.footer - fH, contentW, _pages[i],
            page: i + 1, pages: total);
      }
    }
    return _assemble();
  }

  Uint8List _assemble() {
    final builder = CosDocumentBuilder();
    final pagesDict = CosDictionary({'Type': const CosName('Pages')});
    final pagesRef = builder.add(pagesDict);
    final fontRefs = <PdfStandardFont, CosReference>{};
    CosReference fontRef(PdfStandardFont f) =>
        fontRefs.putIfAbsent(f, () => builder.add(CosDictionary({
              'Type': const CosName('Font'),
              'Subtype': const CosName('Type1'),
              'BaseFont': CosName(f.baseFont),
              'Encoding': const CosName('WinAnsiEncoding'),
            })));
    final imageRefs = Map<Uint8List, CosReference?>.identity();
    final kids = <CosReference>[];
    for (final pg in _pages) {
      final fontDict = CosDictionary();
      for (final f in pg.fonts) {
        fontDict[f.resourceName] = fontRef(f);
      }
      final resources = CosDictionary({'Font': builder.add(fontDict)});
      if (pg.images.isNotEmpty) {
        final xobj = CosDictionary();
        pg.images.forEach((name, bytes) {
          final ref = imageRefs.putIfAbsent(bytes, () {
            final img = _decode(bytes);
            if (img == null) return null;
            return builder.add(img.toXObject((sm) => builder.add(sm)));
          });
          if (ref != null) xobj[name] = ref;
        });
        resources['XObject'] = xobj;
      }
      final content = pg.w.takeBytes();
      final contentRef = builder.add(CosStream(
          CosDictionary({'Length': CosInteger(content.length)}), content));
      kids.add(builder.add(CosDictionary({
        'Type': const CosName('Page'),
        'Parent': pagesRef,
        'MediaBox': CosArray([
          const CosInteger(0),
          const CosInteger(0),
          CosReal(s.width),
          CosReal(s.height),
        ]),
        'Resources': resources,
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
}
