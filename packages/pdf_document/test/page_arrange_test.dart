import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:test/test.dart';

List<String> labelsOf(PdfDocument doc) => [
      for (var i = 0; i < doc.pageCount; i++)
        RegExp(r'\((Page \d+)\)')
                .firstMatch(String.fromCharCodes(doc.page(i).contentBytes()))
                ?.group(1) ??
            '',
    ];

void main() {
  test('reverses only the requested page slots', () {
    final order = PdfPageArrangement.reverse.order(
      pageCount: 6,
      pages: [1, 4, 5],
    );
    expect(order, [0, 5, 2, 3, 4, 1]);
  });

  test('interleaves halves, including uneven selections', () {
    expect(
      PdfPageArrangement.interleaveHalves
          .order(pageCount: 6, pages: [0, 1, 2, 3, 4, 5]),
      [0, 3, 1, 4, 2, 5],
    );
    expect(
      PdfPageArrangement.interleaveHalves
          .order(pageCount: 5, pages: [0, 1, 2, 3, 4]),
      [0, 3, 1, 4, 2],
    );
  });

  test('interleaves a reversed second half and separates odd/even pages', () {
    expect(
      PdfPageArrangement.interleaveReversedHalves
          .order(pageCount: 6, pages: [0, 1, 2, 3, 4, 5]),
      [0, 5, 1, 4, 2, 3],
    );
    expect(
      PdfPageArrangement.interleaveReversedHalves
          .order(pageCount: 5, pages: [0, 1, 2, 3, 4]),
      [0, 4, 1, 3, 2],
    );
    expect(
      PdfPageArrangement.separateOddEven
          .order(pageCount: 5, pages: [0, 1, 2, 3, 4]),
      [0, 2, 4, 1, 3],
    );
    expect(
      PdfPageArrangement.separateOddEven.order(pageCount: 6, pages: [1, 4, 5]),
      [0, 4, 2, 3, 1, 5],
    );
  });

  test('rejects duplicate and out-of-range page indices', () {
    expect(
      () => PdfPageArrangement.reverse.order(pageCount: 3, pages: [1, 1]),
      throwsArgumentError,
    );
    expect(
      () => PdfPageArrangement.reverse.order(pageCount: 3, pages: [3]),
      throwsRangeError,
    );
  });

  test('the generated permutation rearranges actual pages', () {
    final document = PdfDocument.open(buildMultiPagePdf(6));
    final editor = PdfEditor(document);
    editor.reorderPages(PdfPageArrangement.interleaveHalves.order(
      pageCount: document.pageCount,
      pages: List<int>.generate(document.pageCount, (index) => index),
    ));
    expect(
      labelsOf(document),
      ['Page 1', 'Page 4', 'Page 2', 'Page 5', 'Page 3', 'Page 6'],
    );
  });
}
