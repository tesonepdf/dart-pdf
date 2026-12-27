import 'dart:convert';
import 'dart:typed_data';

/// Scrive un documento PWG Raster (PWG 5102.4), il formato che accettano le
/// stampanti senza PDF ne' JPEG: parola "RaS2", poi per ogni facciata
/// un'intestazione di 1796 byte e le righe compresse.
Uint8List pwgRasterDocument(List<Uint8List> pages) {
  final out = BytesBuilder(copy: false)..add(ascii.encode('RaS2'));
  for (final page in pages) {
    out.add(page);
  }
  return out.takeBytes();
}

/// Una facciata da codificare: [rgba] e' grande [width] x [height]; ogni punto
/// viene ripetuto [scale] volte nei due versi.
class PwgPage {
  const PwgPage({
    required this.rgba,
    required this.width,
    required this.height,
    required this.scale,
    required this.dpi,
    required this.color,
    required this.duplex,
    required this.tumble,
    required this.totalPages,
    this.flipX = false,
    this.flipY = false,
  });

  final Uint8List rgba;
  final int width, height, scale, dpi, totalPages;
  final bool color, duplex, tumble, flipX, flipY;
}

/// Intestazione e righe compresse di una facciata.
Uint8List encodePwgPage(PwgPage page) {
  final bpp = page.color ? 3 : 1;
  final width = page.width * page.scale;
  final height = page.height * page.scale;
  final header = Uint8List(1796);
  final view = ByteData.sublistView(header);
  void u32(int offset, int value) => view.setUint32(offset, value);
  header.setAll(0, ascii.encode('PwgRaster'));
  u32(272, page.duplex ? 1 : 0);
  u32(276, page.dpi);
  u32(280, page.dpi);
  u32(340, 1); // copie: sono gia' nelle facciate
  u32(352, (width * 72 / page.dpi).round());
  u32(356, (height * 72 / page.dpi).round());
  u32(368, page.tumble ? 1 : 0);
  u32(372, width);
  u32(376, height);
  u32(384, 8);
  u32(388, 8 * bpp);
  u32(392, width * bpp);
  u32(400, page.color ? 19 : 18); // sRGB oppure sGray
  u32(420, bpp);
  u32(452, page.totalPages);
  u32(456, page.flipX ? 0xFFFFFFFF : 1);
  u32(460, page.flipY ? 0xFFFFFFFF : 1);
  u32(480, 0x00FFFFFF);

  final out = BytesBuilder()..add(header);
  Uint8List line(int y) {
    final source = page.flipY ? page.height - 1 - y : y;
    final bytes = Uint8List(width * bpp);
    var at = 0;
    for (var x = 0; x < page.width; x++) {
      final sx = page.flipX ? page.width - 1 - x : x;
      final p = (source * page.width + sx) * 4;
      final r = page.rgba[p], g = page.rgba[p + 1], b = page.rgba[p + 2];
      for (var k = 0; k < page.scale; k++) {
        if (page.color) {
          bytes[at++] = r;
          bytes[at++] = g;
          bytes[at++] = b;
        } else {
          bytes[at++] = (r * 77 + g * 150 + b * 29) >> 8;
        }
      }
    }
    return bytes;
  }

  bool same(Uint8List a, Uint8List b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Uint8List? pending;
  var repeat = 0;
  void flush() {
    final row = pending;
    if (row == null) return;
    out.addByte(repeat - 1);
    _packLine(out, row, bpp);
  }

  for (var y = 0; y < page.height; y++) {
    final row = line(y);
    for (var k = 0; k < page.scale; k++) {
      if (pending != null && repeat < 256 && same(pending!, row)) {
        repeat++;
      } else {
        flush();
        pending = row;
        repeat = 1;
      }
    }
  }
  flush();
  return out.takeBytes();
}

void _packLine(BytesBuilder out, Uint8List row, int bpp) {
  final count = row.length ~/ bpp;
  bool equal(int a, int b) {
    for (var k = 0; k < bpp; k++) {
      if (row[a * bpp + k] != row[b * bpp + k]) return false;
    }
    return true;
  }

  var i = 0;
  while (i < count) {
    var run = 1;
    while (i + run < count && run < 128 && equal(i, i + run)) {
      run++;
    }
    if (run > 1 || i == count - 1) {
      out.addByte(run - 1);
      out.add(Uint8List.sublistView(row, i * bpp, (i + 1) * bpp));
      i += run;
      continue;
    }
    var literal = 1;
    while (i + literal < count &&
        literal < 128 &&
        (i + literal == count - 1 || !equal(i + literal, i + literal + 1))) {
      literal++;
    }
    out.addByte(literal == 1 ? 0 : 257 - literal);
    out.add(Uint8List.sublistView(row, i * bpp, (i + literal) * bpp));
    i += literal;
  }
}
