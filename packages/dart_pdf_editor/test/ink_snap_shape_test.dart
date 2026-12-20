// Holding the pointer still at the end of a freehand stroke straightens it
// into a line, an ellipse or a rectangle - but only when it is close enough
// to one, so a pause in handwriting is left alone.
import 'dart:math' as math;

import 'package:dart_pdf_editor/src/editing/editing_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a nearly straight stroke becomes its two end points', () {
    final stroke = [
      for (var i = 0; i <= 30; i++) (i * 10.0, 5 * math.sin(i * 0.9)),
    ];
    final shape = pdfSnapInkShape(stroke);
    expect(shape, isNotNull);
    expect(shape!.line, isTrue);
    expect(shape.points, [stroke.first, stroke.last]);
  });

  test('a wobbly loop becomes an ellipse', () {
    final stroke = [
      for (var i = 0; i <= 40; i++)
        (
          200 + 100 * math.cos(i / 40 * 2 * math.pi) + 3 * math.sin(i * 3.0),
          100 + 60 * math.sin(i / 40 * 2 * math.pi) + 3 * math.cos(i * 2.0),
        ),
    ];
    final shape = pdfSnapInkShape(stroke);
    expect(shape, isNotNull);
    expect(shape!.line, isFalse);
    expect(shape.points.length, 49);
    expect(shape.points.first.$1, closeTo(shape.points.last.$1, 1e-6));
  });

  test('a hand-drawn square becomes a rectangle with sharp corners', () {
    final stroke = <(double, double)>[];
    void side(double x0, double y0, double x1, double y1) {
      for (var i = 0; i < 10; i++) {
        final t = i / 10;
        stroke.add((x0 + (x1 - x0) * t + (i.isEven ? 2 : -2),
            y0 + (y1 - y0) * t + (i.isOdd ? 2 : -2)));
      }
    }

    side(0, 0, 100, 0);
    side(100, 0, 100, 100);
    side(100, 100, 0, 100);
    side(0, 100, 2, 6);
    final shape = pdfSnapInkShape(stroke);
    expect(shape, isNotNull);
    expect(shape!.line, isFalse);
    expect(shape.points.length, 10);
    expect(shape.points.first, shape.points[1]);
    expect(shape.points.first, shape.points.last);
  });

  test('a scribble or a short stroke is left alone', () {
    final scribble = [
      for (var i = 0; i <= 40; i++)
        (i * 4.0, 40 * math.sin(i * 1.3) + (i.isEven ? 25 : -25)),
    ];
    expect(pdfSnapInkShape(scribble), isNull);
    expect(pdfSnapInkShape([(0.0, 0.0), (1.0, 1.0)]), isNull);
  });
}
