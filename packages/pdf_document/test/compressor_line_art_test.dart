import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:test/test.dart';

void main() {
  test('lossless defaults never rasterize complex vector pages', () {
    final document = PdfDocument.open(_complexLineArtPdf());
    expect(analyzeComplexLineArt(document).pageIndices, [0]);

    final result = PdfCompressor.optimize(document);
    final output = PdfDocument.open(result.bytes);
    expect(result.pagesRasterized, 0);
    expect(result.steps.map((step) => step.kind),
        isNot(contains(PdfCompressionKind.lineArt)));
    expect(latin1.decode(output.page(0).contentBytes()),
        isNot(contains('/La Do')));
  });

  test('opt-in rasterizes only an eligible page when the result is smaller',
      () {
    final source = _complexLineArtPdf();
    final document = PdfDocument.open(source);
    final jpeg = _smallJpeg();
    final result = PdfCompressor.optimize(
      document,
      options: const PdfCompressionOptions(
        recompressStreams: false,
        removeUnusedResources: false,
        deduplicate: false,
        subsetFonts: false,
        rasterizeComplexLineArt: true,
      ),
      lineArtRasters: {
        0: PdfCompressionRaster(width: 64, height: 64, jpegBytes: jpeg),
      },
    );

    expect(result.pagesRasterized, 1);
    expect(result.steps.map((step) => step.kind),
        contains(PdfCompressionKind.lineArt));
    expect(result.warnings, isEmpty);
    final output = PdfDocument.open(result.bytes);
    expect(output.pageCount, 1);
    final resources = output.cos.resolve(output.page(0).resources['XObject'])
        as CosDictionary;
    final imageRef = resources['La']!;
    final imageStream = output.cos.resolve(imageRef) as CosStream;
    expect(imageStream.dictionary['Filter'], const CosName('DCTDecode'));
    expect(output.page(0).rotation, 0);
    expect(document.page(0).contentBytes().length, greaterThan(64 * 1024),
        reason: 'the input graph must remain unchanged');
  });

  test('text and annotation pages are conservatively excluded', () {
    final text = _complexLineArtPdf(extraContent: 'BT /F1 10 Tf (x) Tj ET');
    final annotated = _complexLineArtPdf(annotated: true);
    expect(analyzeComplexLineArt(PdfDocument.open(text)).pageIndices, isEmpty);
    expect(analyzeComplexLineArt(PdfDocument.open(annotated)).pageIndices,
        isEmpty);
  });

  test('missing or unsafe rasters leave the vector page intact with warning',
      () {
    final source = _complexLineArtPdf();
    final result = PdfCompressor.optimize(
      PdfDocument.open(source),
      options: const PdfCompressionOptions(
        recompressStreams: false,
        removeUnusedResources: false,
        deduplicate: false,
        subsetFonts: false,
        rasterizeComplexLineArt: true,
      ),
    );
    expect(result.pagesRasterized, 0);
    expect(result.warnings.join(' '), contains('no rendered image'));
  });
}

Uint8List _complexLineArtPdf({
  String extraContent = '',
  bool annotated = false,
}) {
  final random = Random(632);
  final content = StringBuffer();
  for (var i = 0; i < 12000; i++) {
    final x1 = random.nextInt(100000);
    final y1 = random.nextInt(100000);
    final x2 = random.nextInt(100000);
    final y2 = random.nextInt(100000);
    content.writeln('$x1 $y1 m $x2 $y2 l S');
  }
  content.write(extraContent);
  final builder = CosDocumentBuilder();
  final pagesDict = CosDictionary({'Type': const CosName('Pages')});
  final pages = builder.add(pagesDict);
  final page = CosDictionary({
    'Type': const CosName('Page'),
    'Parent': pages,
    'MediaBox': _array([0, 0, 612, 792]),
    'Resources': CosDictionary(),
    'Contents': builder.add(CosStream(
      CosDictionary(),
      Uint8List.fromList(content.toString().codeUnits),
    )),
    if (annotated)
      'Annots': CosArray([
        builder.add(CosDictionary({
          'Type': const CosName('Annot'),
          'Subtype': const CosName('Link'),
          'Rect': _array([0, 0, 10, 10]),
        })),
      ]),
  });
  pagesDict
    ..['Kids'] = CosArray([builder.add(page)])
    ..['Count'] = const CosInteger(1);
  final root = builder.add(CosDictionary({
    'Type': const CosName('Catalog'),
    'Pages': pages,
  }));
  return builder.build(root: root);
}

Uint8List _smallJpeg() {
  final pixels = Uint8List(64 * 64 * 3)..fillRange(0, 64 * 64 * 3, 255);
  return image.encodeJpg(
    image.Image.fromBytes(
      width: 64,
      height: 64,
      bytes: pixels.buffer,
      numChannels: 3,
    ),
    quality: 90,
  );
}

CosArray _array(List<int> values) =>
    CosArray([for (final value in values) CosInteger(value)]);
