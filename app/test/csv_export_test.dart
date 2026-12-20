// Esporta come CSV (pdf_conversions.dart): il nome del file, le celle tra
// virgolette, le righe e la lettura di un PDF vero.
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';

import 'package:dart_pdf_editor_app/pdf_conversions.dart';

void main() {
  test('il nome proposto sostituisce .pdf con .csv', () {
    expect(csvExportFileName('Bilancio.pdf'), 'Bilancio.csv');
  });

  group('celle', () {
    test('senza separatore, virgolette o a capo restano come sono', () {
      expect(csvField('Totale 1,5'), 'Totale 1,5');
    });

    test('con il punto e virgola vanno tra virgolette', () {
      expect(csvField('a;b'), '"a;b"');
    });

    test('le virgolette dentro si raddoppiano', () {
      expect(csvField('dice "ciao"'), '"dice ""ciao"""');
    });

    test('un a capo dentro la cella la mette tra virgolette', () {
      expect(csvField('riga 1\nriga 2'), '"riga 1\nriga 2"');
    });

    test('un altro separatore si rispetta', () {
      expect(csvField('a,b', separator: ','), '"a,b"');
      expect(csvField('a;b', separator: ','), 'a;b');
    });
  });

  test('le righe sono separate da a capo e i campi dal punto e virgola', () {
    expect(
      csvFromRows([
        ['Voce', 'Importo'],
        ['Affitto', '1.200,00'],
        ['', 'a;b'],
      ]),
      'Voce;Importo\r\nAffitto;1.200,00\r\n;"a;b"',
    );
  });

  test('un PDF con testo dà delle celle', () async {
    final result = await pdfToCsv(PdfDocument.open(buildClassicPdf()));
    expect(result.cells, greaterThan(0));
    expect(result.rows, greaterThan(0));
    expect(result.text, contains('Hello'));
    expect(result.failedPages, isEmpty);
  });
}
