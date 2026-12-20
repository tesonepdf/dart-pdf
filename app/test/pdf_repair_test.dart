import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';

import 'package:dart_pdf_editor_app/pdf_repair.dart';

void main() {
  test('repairPdf: riscrive un file sano con tutte le pagine', () {
    final bytes = PdfBlankDocument.create(
        pageSize: PdfPageSize.a4, pageCount: 3);
    final result = repairPdf(bytes);
    expect(result.pages, 3);
    expect(PdfDocument.open(result.bytes).pageCount, 3);
  });

  test('repairPdf: tabella dei riferimenti rovinata', () {
    final bytes = Uint8List.fromList(PdfBlankDocument.create(
        pageSize: PdfPageSize.a4, pageCount: 2));
    // si rovina l'offset di startxref: il motore deve cercare gli oggetti
    final text = String.fromCharCodes(bytes);
    final at = text.lastIndexOf('startxref');
    final broken = Uint8List.fromList([
      ...bytes.sublist(0, at),
      ...'startxref\n9\n%%EOF\n'.codeUnits,
    ]);
    final result = repairPdf(broken);
    expect(result.pages, 2);
    final again = String.fromCharCodes(result.bytes);
    expect(again.contains('startxref'), isTrue);
  });

  test('repairPdf: file che non è un PDF', () {
    expect(() => repairPdf(Uint8List.fromList('niente'.codeUnits)),
        throwsA(anything));
  });
}
