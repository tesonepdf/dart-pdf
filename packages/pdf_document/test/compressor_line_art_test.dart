import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:test/test.dart';

void main() {
  test('synthetic scan fixture exposes m l S operations', () {
    final document = PdfDocument.open(_scannedLineArtPdf());
    final content = document.page(0).contentBytes();
    final cursor = ContentStreamParser.cursor(content);
    final counts = <String, int>{};
    String? operator;
    while ((operator = cursor.nextOperator()) != null) {
      counts.update(operator!, (count) => count + 1, ifAbsent: () => 1);
    }
    expect(content, isNotEmpty);
    expect(counts['m'], 1000);
    expect(counts['l'], 1000);
    expect(counts['S'], 1000);
  });

  test('converts a safe dense stroke run to a one-bit image mask', () {
    final source = _scannedLineArtPdf();
    final document = PdfDocument.open(source);
    final analysis = analyzeScannedLineArt(document);
    expect(analysis.warnings.join(' '),
        contains('1 run(s), 1000 stroke(s), 1 candidate run(s)'));
    expect(analysis.strokesDetected, 1000);
    expect(analysis.strokesNotReady, 0);

    final conversion = convertScannedLineArt(document, analysis);
    expect(conversion.strokesConverted, 1000);
    expect(conversion.strokesNotConverted, 0);

    final content = latin1.decode(document.page(0).contentBytes());
    expect(content.startsWith('% preserved prefix\n'), isTrue);
    expect(content.endsWith('% preserved suffix\n'), isTrue);
    expect(content, contains('/DartLineMask0 Do'));
    final xObjects =
        document.cos.resolve(document.page(0).resources['XObject'])
            as CosDictionary;
    final mask =
        document.cos.resolve(xObjects['DartLineMask0']) as CosStream;
    expect(mask.dictionary['ImageMask'], const CosBoolean(true));
    expect(mask.dictionary['BitsPerComponent'], const CosInteger(1));
    expect((mask.dictionary['Decode'] as CosArray).items,
        [const CosInteger(1), const CosInteger(0)]);
    expect(mask.dictionary['Filter'], const CosName('FlateDecode'));
    expect(document.cos.decodeStreamData(mask), everyElement(0xff));
  });

  test('surveys scan-like strokes without preparing replacement masks', () {
    final document = PdfDocument.open(_scannedLineArtPdf());

    expect(PdfCompressor.countScannedLineArtStrokes(document), 1000);
    expect(document.page(0).contentBytes(), isNotEmpty);
    expect(document.page(0).resources.containsKey('XObject'), isFalse);
  });

  test('reports unconverted strokes when disabled and preserves unsafe runs',
      () {
    final source = _scannedLineArtPdf();
    final disabled = PdfCompressor.optimize(
      PdfDocument.open(source),
      options: const PdfCompressionOptions(
        recompressStreams: false,
        removeUnusedResources: false,
        deduplicate: false,
        subsetFonts: false,
      ),
    );
    expect(disabled.unconvertedLineArtStrokes, 1000);
    expect(disabled.warnings.join(' '), contains('Enable line-art conversion'));

    final unsafe = PdfDocument.open(
      _scannedLineArtPdf(prefix: 'q\n% preserved prefix\n'),
    );
    final analysis = analyzeScannedLineArt(unsafe);
    expect(analysis.strokesDetected, 1000);
    expect(analysis.strokesNotReady, 1000);
    final conversion = convertScannedLineArt(unsafe, analysis);
    expect(conversion.strokesConverted, 0);
    expect(conversion.strokesNotConverted, 1000);
    expect(latin1.decode(unsafe.page(0).contentBytes()),
        startsWith('q\n% preserved prefix\n'));
  });

  test('opt-in compression commits the mask only when it reduces the file',
      () {
    final source = _scannedLineArtPdf();
    final result = PdfCompressor.optimize(
      PdfDocument.open(source),
      options: const PdfCompressionOptions(
        recompressStreams: false,
        removeUnusedResources: false,
        deduplicate: false,
        subsetFonts: false,
        convertScannedLineArt: true,
      ),
    );

    expect(result.bytesSaved, greaterThan(0));
    expect(result.lineArtStrokesConverted, 1000);
    expect(result.unconvertedLineArtStrokes, 0);
    expect(result.steps.map((step) => step.kind),
        contains(PdfCompressionKind.lineArt));
    final output = PdfDocument.open(result.bytes);
    final xObjects = output.cos.resolve(
      output.page(0).resources['XObject'],
    ) as CosDictionary;
    expect(xObjects.containsKey('DartLineMask0'), isTrue);
  });

  test('rejects short and off-grid stroke runs', () {
    final short = analyzeScannedLineArt(
        PdfDocument.open(_scannedLineArtPdf(count: 999)));
    expect(short.strokesDetected, 0);
    expect(short.strokesNotReady, 0);

    final offGridDocument = PdfDocument.open(_scannedLineArtPdf(xOffset: 0.25));
    final offGridAnalysis = analyzeScannedLineArt(offGridDocument);
    expect(offGridAnalysis.strokesDetected, 1000);
    expect(offGridAnalysis.strokesNotReady, 1000);
    expect(
      convertScannedLineArt(offGridDocument, offGridAnalysis).strokesConverted,
      0,
    );
  });

  test('converts diagonal segments whose endpoints share the pixel grid', () {
    final document = PdfDocument.open(_scannedLineArtPdf(diagonal: true));
    final analysis = analyzeScannedLineArt(document);
    expect(analysis.strokesDetected, 1000);
    expect(analysis.strokesNotReady, 0);
    expect(convertScannedLineArt(document, analysis).strokesConverted, 1000);
  });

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

Uint8List _scannedLineArtPdf({
  int count = 1000,
  double xOffset = 0.5,
  bool diagonal = false,
  String prefix = '% preserved prefix\n',
}) {
  final content = StringBuffer(prefix);
  for (var i = 0; i < count; i++) {
    if (diagonal) {
      final y = i + 0.5;
      content.writeln('0.5 $y m 1000.5 ${y + 1000} l S');
    } else {
      final x = i + xOffset;
      content.writeln('$x 0 m $x 4 l S');
    }
  }
  content.write('% preserved suffix\n');
  final contentBytes = Uint8List.fromList(latin1.encode(content.toString()));
  final builder = CosDocumentBuilder();
  final pagesDict = CosDictionary({'Type': const CosName('Pages')});
  final pages = builder.add(pagesDict);
  final page = CosDictionary({
    'Type': const CosName('Page'),
    'Parent': pages,
    'MediaBox': _array([0, 0, 1200, 2100]),
    'Resources': CosDictionary(),
    'Contents': builder.add(CosStream(
      CosDictionary({'Length': CosInteger(contentBytes.length)}),
      contentBytes,
    )),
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
  final contentBytes = Uint8List.fromList(content.toString().codeUnits);
  final builder = CosDocumentBuilder();
  final pagesDict = CosDictionary({'Type': const CosName('Pages')});
  final pages = builder.add(pagesDict);
  final page = CosDictionary({
    'Type': const CosName('Page'),
    'Parent': pages,
    'MediaBox': _array([0, 0, 612, 792]),
    'Resources': CosDictionary(),
    'Contents': builder.add(CosStream(
      CosDictionary({'Length': CosInteger(contentBytes.length)}),
      contentBytes,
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
