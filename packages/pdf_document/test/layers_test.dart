import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:test/test.dart';

void main() {
  test('reads layers with name, shown state and nesting', () {
    final layers = PdfLayers.of(_layeredDocument());
    expect(layers.map((l) => l.name), ['Alpha layer', 'Beta layer']);
    expect(layers.map((l) => l.visible), [true, false]);
    expect(layers.map((l) => l.depth), [0, 1]);
  });

  test('a document without layers has none', () {
    final builder = CosDocumentBuilder();
    final pages = builder.add(CosDictionary({
      'Type': const CosName('Pages'),
      'Kids': CosArray([]),
      'Count': const CosInteger(0),
    }));
    final document = PdfDocument.open(builder.build(
        root: builder.add(CosDictionary({
      'Type': const CosName('Catalog'),
      'Pages': pages,
    }))));
    expect(PdfLayers.of(document), isEmpty);
  });

  test('setLayersVisible writes a revision that others read', () {
    final document = _layeredDocument();
    final layers = PdfLayers.of(document);
    final editor = PdfEditor(document)
      ..setLayersVisible({
        layers[0].reference: false,
        layers[1].reference: true,
      });
    expect(editor.hasChanges, isTrue);
    // every page may hold a layer: the whole document is affected
    expect(editor.impact.visualPages, isNull);
    expect(editor.impact.contentPages, isNull);
    final reopened = PdfDocument.open(editor.save());
    expect(PdfLayers.of(reopened).map((l) => l.visible), [false, true]);
  });

  test('a layer that already has the state changes nothing', () {
    final document = _layeredDocument();
    final layers = PdfLayers.of(document);
    final editor = PdfEditor(document)
      ..setLayersVisible({
        layers[0].reference: true,
        layers[1].reference: false,
      });
    expect(editor.hasChanges, isFalse);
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

