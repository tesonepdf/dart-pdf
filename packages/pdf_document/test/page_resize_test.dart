import 'dart:convert';

import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:test/test.dart';

void main() {
  PdfDocument roundTrip(void Function(PdfEditor) edit) {
    final editor = PdfEditor(PdfDocument.open(buildClassicPdf()));
    edit(editor);
    return PdfDocument.open(editor.save());
  }

  String stream(PdfDocument doc, CosObject item) =>
      latin1.decode(doc.cos.decodeStreamData(doc.cos.resolve(item) as CosStream));

  CosArray contents(PdfDocument doc) =>
      doc.cos.resolve(doc.page(0).dict['Contents']) as CosArray;

  const a4 = PdfPageSize.a4;

  test('adatta al foglio: carta nuova, contenuto avvolto e scalato', () {
    final doc = roundTrip((e) => e.resizePages([0], a4.width, a4.height));
    final page = doc.page(0);
    expect(page.mediaBox.width, closeTo(a4.width, 0.01));
    expect(page.mediaBox.height, closeTo(a4.height, 0.01));
    expect(page.cropBox.width, closeTo(a4.width, 0.01));
    // la scala e' quella dell'asse piu' stretto: 595.28 / 612
    final items = contents(doc).items;
    expect(items, hasLength(3));
    final prologue = stream(doc, items.first);
    expect(prologue, startsWith('q 0.97268 0 0 0.97268'));
    expect(prologue, contains('0 0 612 792 re W n'));
    expect(stream(doc, items.last).trim(), 'Q');
    // il contenuto originale non e' stato riscritto
    expect(stream(doc, items[1]), contains('(Hello, world!) Tj'));
  });

  test('mantieni la misura: scala 1 e contenuto centrato', () {
    final doc = roundTrip((e) => e.resizePages([0], a4.width, a4.height,
        mode: PdfPageResizeMode.keepContentSize));
    final prologue = stream(doc, contents(doc).items.first);
    // (595.28 - 612) / 2 = -8.36 ; (841.89 - 792) / 2 = 24.945
    expect(prologue, startsWith('q 1 0 0 1 -8.36 24.945 cm'));
  });

  test('una pagina gia della misura chiesta non si tocca', () {
    final doc = roundTrip((e) => e.resizePages([0], 612, 792));
    expect(doc.page(0).dict['Contents'] is CosArray, isFalse);
    expect(doc.page(0).mediaBox.width, 612);
  });

  test('le annotazioni seguono il contenuto', () {
    final doc = roundTrip((e) {
      e.addFreeText(0, const PdfRect(100, 100, 200, 140), 'ciao');
      e.resizePages([0], a4.width, a4.height);
    });
    final scale = a4.width / 612;
    final dy = (a4.height - 792 * scale) / 2;
    final rect = doc.page(0).annotations.single.rect;
    expect(rect.left, closeTo(100 * scale, 0.01));
    expect(rect.right, closeTo(200 * scale, 0.01));
    expect(rect.bottom, closeTo(100 * scale + dy, 0.01));
    expect(rect.top, closeTo(140 * scale + dy, 0.01));
  });

  test('misure non valide o pagine fuori dal documento danno un errore', () {
    final editor = PdfEditor(PdfDocument.open(buildClassicPdf()));
    expect(() => editor.resizePages([0], 0, 100), throwsArgumentError);
    expect(() => editor.resizePages([0], 100, double.nan), throwsArgumentError);
    expect(() => editor.resizePages([3], 100, 100), throwsRangeError);
  });
}
