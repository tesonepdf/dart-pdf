// Il filtro delle pagine (page_filter.dart): l'elenco scritto a mano e i
// criteri che scelgono le pagine da mostrare o nascondere.
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';

void main() {
  final document = PdfDocument.open(PdfBlankDocument.create(
    pageSize: const PdfPageSize(200, 300),
    pageCount: 6,
  ));

  group('elenco di pagine', () {
    test('numeri e intervalli', () {
      expect(parsePdfPageList('1-3, 5', 6), {0, 1, 2, 4});
      expect(parsePdfPageList('2;4 6', 6), {1, 3, 5});
    });

    test('intervalli aperti', () {
      expect(parsePdfPageList('4-', 6), {3, 4, 5});
      expect(parsePdfPageList('-2', 6), {0, 1});
    });

    test('un elenco sbagliato non e\' valido', () {
      expect(parsePdfPageList('', 6), isNull);
      expect(parsePdfPageList('0', 6), isNull);
      expect(parsePdfPageList('7', 6), isNull);
      expect(parsePdfPageList('5-2', 6), isNull);
      expect(parsePdfPageList('a', 6), isNull);
      expect(parsePdfPageList('2-3-4', 6), isNull);
    });
  });

  group('criteri', () {
    test('pari e dispari contano da 1', () {
      expect(pdfPagesMatching(document, PdfPageFilterKind.even), {1, 3, 5});
      expect(pdfPagesMatching(document, PdfPageFilterKind.odd), {0, 2, 4});
    });

    test('le pagine bianche senza annotazioni sono vuote', () {
      expect(pdfPagesMatching(document, PdfPageFilterKind.blank),
          {0, 1, 2, 3, 4, 5});
      expect(pdfPagesMatching(document, PdfPageFilterKind.notBlank), isEmpty);
      expect(pdfPagesMatching(document, PdfPageFilterKind.withNotes), isEmpty);
      expect(pdfPagesMatching(document, PdfPageFilterKind.withoutAnnotations),
          {0, 1, 2, 3, 4, 5});
    });

    test('verticali e orizzontali', () {
      expect(pdfPagesMatching(document, PdfPageFilterKind.portrait),
          {0, 1, 2, 3, 4, 5});
      expect(pdfPagesMatching(document, PdfPageFilterKind.landscape), isEmpty);
    });

    test('le pagine trovate dalla ricerca', () {
      expect(
          pdfPagesMatching(document, PdfPageFilterKind.searchHits,
              searchPages: {0, 3, 42}),
          {0, 3});
      final hidden = pdfHiddenPagesFor(
        document,
        const PdfPageFilter(kind: PdfPageFilterKind.searchHits),
        searchPages: {0, 3},
      );
      expect(hidden, {1, 2, 4, 5});
    });

    test('le pagine scelte nelle miniature', () {
      expect(
          pdfPagesMatching(document, PdfPageFilterKind.selected,
              selected: {1, 4, 9}),
          {1, 4});
    });
  });

  group('pagine nascoste', () {
    test('mostra solo il gruppo: si nascondono le altre', () {
      final hidden = pdfHiddenPagesFor(
        document,
        const PdfPageFilter(kind: PdfPageFilterKind.odd),
      );
      expect(hidden, {1, 3, 5});
    });

    test('nascondi il gruppo: si nascondono proprio quelle', () {
      final hidden = pdfHiddenPagesFor(
        document,
        const PdfPageFilter(
            kind: PdfPageFilterKind.even, showMatching: false),
      );
      expect(hidden, {1, 3, 5});
    });

    test('nessun criterio non nasconde niente', () {
      expect(pdfHiddenPagesFor(document, const PdfPageFilter()), isEmpty);
    });

    test('un elenco non valido da' ' null', () {
      expect(
        pdfHiddenPagesFor(
          document,
          const PdfPageFilter(
              kind: PdfPageFilterKind.range, rangeText: '99'),
        ),
        isNull,
      );
    });

    test('un elenco scritto a mano', () {
      final hidden = pdfHiddenPagesFor(
        document,
        const PdfPageFilter(kind: PdfPageFilterKind.range, rangeText: '2-3'),
      );
      expect(hidden, {0, 3, 4, 5});
    });
  });
}
