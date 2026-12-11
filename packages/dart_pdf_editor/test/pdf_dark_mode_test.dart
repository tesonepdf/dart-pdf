import 'package:flutter_test/flutter_test.dart';
import 'package:dart_pdf_editor/src/pdf_dark_mode.dart';

void main() {
  test('brightness curve inverts page tones while retaining mid-gray', () {
    const curve = PdfDarkModeToneCurve(strength: 0.84);

    expect(curve.map(1), closeTo(0.16, 0.0001));
    expect(curve.map(0), closeTo(0.84, 0.0001));
    expect(curve.map(0.5), closeTo(0.5, 0.0001));
  });
}
