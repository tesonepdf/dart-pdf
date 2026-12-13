import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A one-page PDF made [extra] bytes heavier by a comment placed just before
/// `startxref`, so every offset in the file stays valid.
Uint8List _heavyPdf(int extra) {
  final base = buildMultiPagePdf(1);
  final at = latin1.decode(base).lastIndexOf('startxref');
  final out = Uint8List(base.length + extra)
    ..setRange(0, at, base)
    ..fillRange(at, at + extra, 0x20)
    ..setRange(at + extra, base.length + extra, base, at);
  out[at] = 0x25; // %
  out[at + extra - 1] = 0x0A;
  return out;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a large session buffer grows with bounded slack, not by doubling', () {
    final controller = PdfEditingController(_heavyPdf(16 << 20));
    addTearDown(controller.dispose);
    final before = controller.bytes.length;

    final changed = controller.apply((editor) {
      editor.addInk(0, [
        [(10.0, 10.0), (50.0, 50.0)],
      ]);
    });

    expect(changed, isTrue);
    expect(controller.bytes.length, greaterThan(before));
    expect(controller.bytes.buffer.lengthInBytes,
        lessThanOrEqualTo(controller.bytes.length + (9 << 20)));
    expect(controller.bytes.buffer.lengthInBytes, lessThan(before * 2));
  });

  test('controller.bytes is the same instance until the revision changes', () {
    final controller = PdfEditingController(buildMultiPagePdf(1));
    addTearDown(controller.dispose);
    void ink(double at) => controller.apply((editor) {
          editor.addInk(0, [
            [(at, at), (at + 40, at + 40)],
          ]);
        });

    final opened = controller.bytes;
    expect(identical(controller.bytes, opened), isTrue);

    ink(10);
    final first = controller.bytes;
    expect(identical(first, opened), isFalse);
    expect(identical(controller.bytes, first), isTrue);

    // Undo, then a different edit written over the undone one.
    controller.undo();
    ink(11);
    expect(identical(controller.bytes, first), isFalse);
  });
}
