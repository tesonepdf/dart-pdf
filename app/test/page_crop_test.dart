import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dart_pdf_editor_app/page_crop.dart';

Uint8List _page(int w, int h, void Function(int x, int y, void Function() ink)
    visit) {
  final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      visit(x, y, () {
        final p = (y * w + x) * 4;
        rgba[p] = 0;
        rgba[p + 1] = 0;
        rgba[p + 2] = 0;
      });
    }
  }
  return rgba;
}

void main() {
  test('contentBoundsInBitmap: il rettangolo dell\'inchiostro', () {
    final rgba = _page(100, 200, (x, y, ink) {
      if (x >= 20 && x <= 60 && y >= 30 && y <= 150) ink();
    });
    final box = contentBoundsInBitmap(rgba, 100, 200)!;
    expect([box.l, box.t, box.r, box.b], [20, 30, 60, 150]);
  });

  test('contentBoundsInBitmap: pagina vuota e polvere', () {
    expect(contentBoundsInBitmap(_page(50, 50, (x, y, ink) {}), 50, 50),
        isNull);
    final dust = _page(50, 50, (x, y, ink) {
      if (x == 10 && y == 10) ink();
    });
    expect(contentBoundsInBitmap(dust, 50, 50), isNull);
  });

  test('headerFooterCut: toglie intestazione e piè di pagina', () {
    final rgba = _page(100, 400, (x, y, ink) {
      final header = y >= 10 && y <= 20;
      final body = y >= 100 && y <= 300;
      final footer = y >= 380 && y <= 390;
      if ((header || body || footer) && x >= 10 && x <= 90) ink();
    });
    final cut = headerFooterCut(rgba, 100, 400)!;
    expect(cut.top, inInclusiveRange(21, 99));
    expect(cut.bottom, inInclusiveRange(301, 379));
  });

  test('headerFooterCut: niente da togliere', () {
    final rgba = _page(100, 400, (x, y, ink) {
      if (y >= 100 && y <= 300 && x >= 10 && x <= 90) ink();
    });
    expect(headerFooterCut(rgba, 100, 400), isNull);
  });
}
