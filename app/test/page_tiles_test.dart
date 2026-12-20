import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';

import 'package:dart_pdf_editor_app/page_tiles.dart';

void main() {
  test('tileRects: ordine di lettura e copertura intera', () {
    final rects = tileRects(const PdfRect(0, 0, 600, 400), 3, 2);
    expect(rects, hasLength(6));
    expect(rects.first, const PdfRect(0, 200, 200, 400));
    expect(rects[2], const PdfRect(400, 200, 600, 400));
    expect(rects.last, const PdfRect(400, 0, 600, 200));
  });

  test('pageToTilesPdf: un foglio per tassello', () {
    final doc = PdfDocument.open(buildClassicPdf());
    final out = PdfDocument.open(pageToTilesPdf(doc, 0, 2, 2));
    expect(out.pageCount, 4);
    final a = out.page(0).cropBox, d = out.page(3).cropBox;
    expect(a.width, closeTo(306, 0.01));
    expect(a.height, closeTo(396, 0.01));
    expect(a.left, closeTo(0, 0.01));
    expect(a.top, closeTo(792, 0.01));
    expect(d.right, closeTo(612, 0.01));
    expect(d.bottom, closeTo(0, 0.01));
    expect(doc.pageCount, 1);
  });

  test('pageToTilesPdf: divisione non valida', () {
    final doc = PdfDocument.open(buildClassicPdf());
    expect(() => pageToTilesPdf(doc, 0, 1, 1), throwsArgumentError);
  });
}
