import 'package:pdf_document/pdf_document.dart';
import 'package:test/test.dart';

void main() {
  // "مرحبا" (ciao) e i suoi caratteri, nell'ordine logico
  const arabic = 'مرحبا';
  final reversedArabic = String.fromCharCodes(arabic.runes.toList().reversed);

  test('le cifre arabo-indiche restano da sinistra a destra', () {
    // un paragrafo da destra a sinistra: l'ordine delle parti si inverte, le
    // lettere si rovesciano, i numeri restano come sono
    final visual =
        pdfVisualText('$arabic ١٢٣', PdfTextDirection.rtl); // AN: 0660-0669
    expect(visual, '١٢٣ $reversedArabic');
  });

  test('le cifre arabo-indiche estese (persiano) restano da sinistra a destra',
      () {
    final visual =
        pdfVisualText('$arabic ۱۲۳', PdfTextDirection.rtl); // EN: 06F0-06F9
    expect(visual, '۱۲۳ $reversedArabic');
  });

  test('le cifre europee non cambiano', () {
    expect(pdfVisualText('$arabic 123', PdfTextDirection.rtl),
        '123 $reversedArabic');
  });

  test('un testo che comincia con una cifra arabo-indica prende la direzione '
      'della prima lettera forte, non della cifra', () {
    expect(pdfTextLooksRtl('١٢٣ hello'), isFalse);
    expect(pdfTextLooksRtl('١٢٣ $arabic'), isTrue);
    expect(pdfTextLooksRtl('١٢٣'), isFalse);
  });
}
