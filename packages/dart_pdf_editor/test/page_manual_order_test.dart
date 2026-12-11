import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parsePageSequence', () {
    test('numeri separati da virgole, punti e virgola o spazi', () {
      expect(parsePageSequence('3, 1,2;5 4'), [2, 0, 1, 4, 3]);
    });

    test('intervalli, anche all\'indietro', () {
      expect(parsePageSequence('1-3, 7-5'), [0, 1, 2, 6, 5, 4]);
    });

    test('testo vuoto o non valido', () {
      expect(parsePageSequence(''), isNull);
      expect(parsePageSequence('  , '), isNull);
      expect(parsePageSequence('a, 2'), isNull);
      expect(parsePageSequence('0, 1'), isNull);
      expect(parsePageSequence('2-x'), isNull);
    });
  });
}
