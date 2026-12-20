import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_graphics/pdf_graphics.dart' show PdfTextExtractor;

import 'package:dart_pdf_editor_app/merge_index.dart';

void main() {
  PdfDocument docOf(int pages) => PdfDocument.open(
      PdfBlankDocument.create(pageSize: PdfPageSize.a4, pageCount: pages));

  test('indexTitle toglie .pdf', () {
    expect(indexTitle('Contratto.PDF'), 'Contratto');
    expect(indexTitle('note.txt'), 'note.txt');
  });

  test('addMergeIndex: pagina d\'indice e segnalibri', () {
    final merged = PdfMerger.merge([
      PdfBlankDocument.create(pageSize: PdfPageSize.a4, pageCount: 2),
      PdfBlankDocument.create(pageSize: PdfPageSize.a4, pageCount: 3),
    ]);
    final out = addMergeIndex(merged, ['a.pdf', 'b.pdf'], [2, 3]);
    final doc = PdfDocument.open(out);
    expect(doc.pageCount, 6);
    final text = PdfTextExtractor.extract(doc, 0).text;
    expect(text, contains('Indice'));
    expect(text, contains('a'));
    expect(text, contains('b'));
    expect(text, contains('2'));
    expect(text, contains('4'));
  });

  test('addMergeIndex: con un solo documento non cambia niente', () {
    final bytes = PdfBlankDocument.create(
        pageSize: PdfPageSize.a4, pageCount: 2);
    expect(addMergeIndex(bytes, ['a.pdf'], [2]), same(bytes));
    expect(docOf(1).pageCount, 1);
  });
}
