import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_graphics/pdf_graphics.dart';
import 'package:test/test.dart';

void main() {
  test('extracted text (copy) follows the layers that are shown', () {
    final document = _layeredDocument();
    final before = PdfTextExtractor.extract(document, 0).text;
    expect(before, contains('Alpha'));
    expect(before, isNot(contains('Beta')));

    final layers = PdfLayers.of(document);
    final editor = PdfEditor(document)
      ..setLayersVisible({
        layers[0].reference: false,
        layers[1].reference: true,
      });
    final after = PdfTextExtractor.extract(PdfDocument.open(editor.save()), 0)
        .text;
    expect(after, contains('Beta'));
    expect(after, isNot(contains('Alpha')));
  });
}

PdfDocument _layeredDocument() {
  final builder = CosDocumentBuilder();
  final pages = CosDictionary({'Type': const CosName('Pages')});
  final root = builder.add(pages);
  final a = builder.add(CosDictionary({
    'Type': const CosName('OCG'),
    'Name': CosString.fromText('Alpha layer'),
  }));
  final b = builder.add(CosDictionary({
    'Type': const CosName('OCG'),
    'Name': CosString.fromText('Beta layer'),
  }));
  final content = (ContentWriter()
        ..op('/OC /LA BDC')
        ..beginText()
        ..font('F1', 12)
        ..textAt(40, 700)
        ..showText('Alpha')
        ..endText()
        ..endMarkedContent()
        ..op('/OC /LB BDC')
        ..beginText()
        ..font('F1', 12)
        ..textAt(40, 650)
        ..showText('Beta')
        ..endText()
        ..endMarkedContent())
      .takeBytes();
  final page = builder.add(CosDictionary({
    'Type': const CosName('Page'),
    'Parent': root,
    'MediaBox': CosArray(const [
      CosInteger(0),
      CosInteger(0),
      CosInteger(612),
      CosInteger(792)
    ]),
    'Contents': builder.add(CosStream(
        CosDictionary({'Length': CosInteger(content.length)}), content)),
    'Resources': CosDictionary({
      'Properties': CosDictionary({'LA': a, 'LB': b}),
      'Font': CosDictionary({
        'F1': CosDictionary({
          'Type': const CosName('Font'),
          'Subtype': const CosName('Type1'),
          'BaseFont': const CosName('Helvetica'),
        })
      })
    }),
  }));
  pages['Kids'] = CosArray([page]);
  pages['Count'] = const CosInteger(1);
  return PdfDocument.open(builder.build(
      root: builder.add(CosDictionary({
    'Type': const CosName('Catalog'),
    'Pages': root,
    'OCProperties': CosDictionary({
      'OCGs': CosArray([a, b]),
      'D': CosDictionary({
        'BaseState': const CosName('ON'),
        'OFF': CosArray([b]),
        'Order': CosArray([a, CosArray([b])]),
      }),
    }),
  }))));
}

