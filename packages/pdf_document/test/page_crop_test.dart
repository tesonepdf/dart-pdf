import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:test/test.dart';

void main() {
  PdfDocument roundTrip(List<int> Function(PdfEditor) edit,
      {List<int>? changed}) {
    final editor = PdfEditor(PdfDocument.open(buildClassicPdf()));
    final result = edit(editor);
    if (changed != null) changed.addAll(result);
    return PdfDocument.open(editor.save());
  }

  test('ritaglia: il CropBox diventa il rettangolo dato', () {
    final changed = <int>[];
    final doc = roundTrip(
      (e) => e.cropPages({0: const PdfRect(50, 100, 300, 400)}),
      changed: changed,
    );
    expect(changed, [0]);
    final box = doc.page(0).cropBox;
    expect(box.left, closeTo(50, 0.01));
    expect(box.bottom, closeTo(100, 0.01));
    expect(box.right, closeTo(300, 0.01));
    expect(box.top, closeTo(400, 0.01));
    // il MediaBox non cambia
    expect(doc.page(0).mediaBox.width, closeTo(612, 0.01));
  });

  test('ritaglia: non allarga e ignora i rettangoli troppo piccoli', () {
    final changed = <int>[];
    final doc = roundTrip(
      (e) => e.cropPages({0: const PdfRect(-100, -100, 2000, 2000)}),
      changed: changed,
    );
    expect(changed, isEmpty);
    expect(doc.page(0).cropBox.width, closeTo(612, 0.01));
    final tiny = <int>[];
    roundTrip((e) => e.cropPages({0: const PdfRect(10, 10, 10.5, 400)}),
        changed: tiny);
    expect(tiny, isEmpty);
  });
}
