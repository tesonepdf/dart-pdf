import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lo strato dei glifi con shader sul Web e spento di default', () {
    // Finche' non e' verificato nei browser, il Web resta sul disegno normale
    // delle pagine: chi lo vuole lo accende apposta.
    expect(PdfPageView.webSlugGlyphLayer, isFalse);
  });
}
