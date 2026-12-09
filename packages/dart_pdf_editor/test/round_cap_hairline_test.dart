import 'dart:ui' show StrokeCap;

import 'package:dart_pdf_editor/src/canvas_device.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CanvasPdfDevice.capForStroke', () {
    test('cap tondo su un tratto largo resta tondo', () {
      expect(CanvasPdfDevice.capForStroke(1, 0.5), StrokeCap.round);
    });

    test('cap tondo su un tratto a larghezza zero diventa quadrato', () {
      expect(CanvasPdfDevice.capForStroke(1, 0), StrokeCap.square);
    });

    test('gli altri cap non cambiano con la larghezza', () {
      expect(CanvasPdfDevice.capForStroke(0, 0), StrokeCap.butt);
      expect(CanvasPdfDevice.capForStroke(2, 0), StrokeCap.square);
      expect(CanvasPdfDevice.capForStroke(2, 3), StrokeCap.square);
    });
  });
}
