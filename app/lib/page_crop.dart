import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dart_pdf_editor/dart_pdf_editor.dart' show PdfPageExport;
import 'package:pdf_document/pdf_document.dart';

// Ritaglio delle pagine: al contenuto (toglie i margini vuoti) e senza
// intestazioni e piè di pagina. Lavora sull'immagine della pagina, quindi
// vale anche per le scansioni; il PDF non si riscrive, cambia solo l'area
// visibile (/CropBox).

/// Estremi inclusi, in pixel, origine in alto a sinistra.
class InkBox {
  const InkBox(this.l, this.t, this.r, this.b);

  final int l;
  final int t;
  final int r;
  final int b;
}

bool _isInk(Uint8List rgba, int p) {
  final a = rgba[p + 3];
  if (a < 16) return false;
  final lum = (rgba[p] * 77 + rgba[p + 1] * 151 + rgba[p + 2] * 28) >> 8;
  return lum < 240;
}

/// Quanti pixel "con inchiostro" ha ogni riga e ogni colonna.
({List<int> rows, List<int> cols}) inkProfile(Uint8List rgba, int w, int h) {
  final rows = List<int>.filled(h, 0);
  final cols = List<int>.filled(w, 0);
  if (w <= 0 || h <= 0 || rgba.length < w * h * 4) {
    return (rows: rows, cols: cols);
  }
  for (var y = 0; y < h; y++) {
    var p = y * w * 4;
    for (var x = 0; x < w; x++, p += 4) {
      if (_isInk(rgba, p)) {
        rows[y]++;
        cols[x]++;
      }
    }
  }
  return (rows: rows, cols: cols);
}

/// Il rettangolo più piccolo che contiene tutto l'inchiostro, o null se la
/// pagina è vuota. Una riga o colonna con un solo pixel scuro è polvere di
/// scansione e non conta.
InkBox? contentBoundsInBitmap(Uint8List rgba, int w, int h) {
  final profile = inkProfile(rgba, w, h);
  int? first(List<int> v) {
    for (var i = 0; i < v.length; i++) {
      if (v[i] >= 2) return i;
    }
    return null;
  }

  int? last(List<int> v) {
    for (var i = v.length - 1; i >= 0; i--) {
      if (v[i] >= 2) return i;
    }
    return null;
  }

  final t = first(profile.rows), b = last(profile.rows);
  final l = first(profile.cols), r = last(profile.cols);
  if (t == null || b == null || l == null || r == null) return null;
  return InkBox(l, t, r, b);
}

/// Dove tagliare per togliere intestazione e piè di pagina: [top] è la prima
/// riga da tenere e [bottom] l'ultima. Un'intestazione è un blocco di righe
/// nel 15% in alto della pagina, staccato dal resto da uno spazio vuoto di
/// almeno l'1,2% dell'altezza; il piè di pagina è lo stesso in basso. Se non
/// ce n'è nessuno dei due torna null.
({int top, int bottom})? headerFooterCut(Uint8List rgba, int w, int h) {
  final rows = inkProfile(rgba, w, h).rows;
  final blocks = <(int, int)>[];
  final minGap = math.max(4, (h * 0.012).round());
  int? start;
  var gap = 0;
  for (var y = 0; y < h; y++) {
    if (rows[y] >= 2) {
      start ??= y;
      gap = 0;
    } else if (start != null) {
      gap++;
      if (gap >= minGap) {
        blocks.add((start, y - gap));
        start = null;
        gap = 0;
      }
    }
  }
  if (start != null) blocks.add((start, h - 1 - gap));
  if (blocks.length < 2) return null;

  var top = 0;
  var bottom = h - 1;
  var found = false;
  final head = blocks.first;
  if (head.$2 < h * 0.15 && blocks.length >= 2) {
    top = (head.$2 + blocks[1].$1) ~/ 2;
    found = true;
  }
  final foot = blocks.last;
  final minBlocks = found ? 3 : 2;
  if (foot.$1 > h * 0.85 && blocks.length >= minBlocks) {
    bottom = (blocks[blocks.length - 2].$2 + foot.$1) ~/ 2;
    found = true;
  }
  if (!found || bottom - top < h * 0.3) return null;
  return (top: top, bottom: bottom);
}

/// Cosa ritagliare in [cropPagesByImage].
enum PageCropKind { content, headerFooter }

class _PageBitmap {
  const _PageBitmap(this.rgba, this.w, this.h);

  final Uint8List rgba;
  final int w;
  final int h;
}

Future<_PageBitmap?> _renderPage(PdfPage page, PdfRect box) async {
  var scale = 1.0;
  final longSide = math.max(box.width, box.height);
  if (longSide * scale > 1600) scale = 1600 / longSide;
  final png = await PdfPageExport.exportPage(page,
      scale: scale, annotations: true, rotation: 0);
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  codec.dispose();
  final image = frame.image;
  final w = image.width, h = image.height;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  if (data == null) return null;
  return _PageBitmap(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), w, h);
}

/// Per ogni pagina il nuovo rettangolo visibile (nello spazio non ruotato
/// della pagina), o niente se la pagina non va toccata (vuota, o niente da
/// togliere). [margin] sono i punti di bordo da lasciare attorno al contenuto.
/// [onProgress] riceve il numero di pagine già guardate.
Future<Map<int, PdfRect>> cropPagesByImage(
  PdfDocument document,
  PageCropKind kind, {
  double margin = 10,
  void Function(int done)? onProgress,
}) async {
  final result = <int, PdfRect>{};
  for (var i = 0; i < document.pageCount; i++) {
    onProgress?.call(i);
    final page = document.page(i);
    final box = page.cropBox;
    if (box.width <= 0 || box.height <= 0) continue;
    final bmp = await _renderPage(page, box);
    if (bmp == null) continue;
    final sx = bmp.w / box.width, sy = bmp.h / box.height;
    double xAt(num px) => box.left + px / sx;
    double yAt(num py) => box.top - py / sy;
    switch (kind) {
      case PageCropKind.content:
        final ink = contentBoundsInBitmap(bmp.rgba, bmp.w, bmp.h);
        if (ink == null) continue;
        result[i] = PdfRect(
          xAt(ink.l) - margin,
          yAt(ink.b + 1) - margin,
          xAt(ink.r + 1) + margin,
          yAt(ink.t) + margin,
        ).intersect(box);
      case PageCropKind.headerFooter:
        final cut = headerFooterCut(bmp.rgba, bmp.w, bmp.h);
        if (cut == null) continue;
        result[i] = PdfRect(
          box.left,
          yAt(cut.bottom + 1),
          box.right,
          yAt(cut.top),
        );
    }
  }
  return result;
}
