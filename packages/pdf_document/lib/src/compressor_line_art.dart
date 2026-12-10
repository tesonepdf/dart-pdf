import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:pdf_cos/pdf_cos.dart';

import 'document.dart';
import 'page.dart';

/// A JPEG-rendered page supplied to the optional line-art pass.
class PdfCompressionRaster {
  const PdfCompressionRaster({
    required this.width,
    required this.height,
    required this.jpegBytes,
  });

  final int width;
  final int height;
  final Uint8List jpegBytes;
}

/// A conservative preflight result for pages made only from dense vector paths.
class PdfLineArtAnalysis {
  PdfLineArtAnalysis({
    required this.pageIndices,
    required List<String> warnings,
  }) : warnings = List.unmodifiable(warnings);

  final List<int> pageIndices;
  final List<String> warnings;
}

/// Changes made by the optional complex line-art rasterization pass.
class PdfLineArtRasterizationStats {
  const PdfLineArtRasterizationStats({
    required this.pagesRasterized,
    required this.warnings,
  });

  final int pagesRasterized;
  final List<String> warnings;
}

/// Finds pages with at least 10,000 vector path segments and 64 KiB of content.
///
/// The accepted content grammar is intentionally narrow: path construction,
/// path painting, basic transforms, line style and device-colour operators.
/// Text, images, clipping, shadings, transparency, marked content, annotations,
/// and malformed or oversized streams make a page ineligible.
PdfLineArtAnalysis analyzeComplexLineArt(PdfDocument document) {
  final eligible = <int>[];
  var preserved = 0;
  var uncertain = 0;
  for (var index = 0; index < document.pageCount; index++) {
    try {
      if (_isComplexLineArt(document.page(index))) {
        eligible.add(index);
      } else {
        preserved++;
      }
    } on Object {
      uncertain++;
    }
  }
  return PdfLineArtAnalysis(
    pageIndices: List.unmodifiable(eligible),
    warnings: [
      if (preserved > 0)
        '$preserved page(s) were preserved because they did not meet the '
            'conservative line-art criteria.',
      if (uncertain > 0)
        '$uncertain page(s) were preserved because line-art content could not '
            'be safely analysed.',
    ],
  );
}

PdfLineArtRasterizationStats rasterizeComplexLineArt(
  PdfDocument document,
  PdfLineArtAnalysis analysis,
  Map<int, PdfCompressionRaster> rasters,
) {
  final warnings = <String>[];
  final eligible = analysis.pageIndices.toSet();
  final missing = eligible.difference(rasters.keys.toSet());
  if (missing.isNotEmpty) {
    warnings.add('${missing.length} eligible line-art page(s) were preserved '
        'because no rendered image was supplied.');
  }
  final unused = rasters.keys.toSet().difference(eligible);
  if (unused.isNotEmpty) {
    warnings.add('${unused.length} supplied raster image(s) were ignored '
        'because their pages did not pass the line-art safety checks.');
  }

  final updater = CosIncrementalUpdater(document.cos);
  var count = 0;
  for (final index in analysis.pageIndices) {
    final raster = rasters[index];
    if (raster == null) continue;
    final page = document.page(index);
    try {
      final decoder = image.JpegDecoder();
      final info = decoder.startDecode(raster.jpegBytes);
      final orientation =
          image.decodeJpgExif(raster.jpegBytes)?.imageIfd.orientation;
      if (info == null ||
          info.width != raster.width ||
          info.height != raster.height ||
          decoder.info!.numComponents != 3 ||
          (orientation != null && orientation != 1) ||
          raster.width * raster.height > 16000000 ||
          raster.jpegBytes.length > 64 * 1024 * 1024) {
        throw const FormatException('invalid JPEG dimensions or payload');
      }

      final crop = page.cropBox;
      final rotated = page.rotation == 90 || page.rotation == 270;
      final width = rotated ? crop.height : crop.width;
      final height = rotated ? crop.width : crop.height;
      if (!width.isFinite ||
          !height.isFinite ||
          width <= 0 ||
          height <= 0 ||
          width > 14400 ||
          height > 14400) {
        throw const FormatException('invalid page dimensions');
      }
      final imageRef = updater.addObject(CosStream(
        CosDictionary({
          'Type': const CosName('XObject'),
          'Subtype': const CosName('Image'),
          'Width': CosInteger(raster.width),
          'Height': CosInteger(raster.height),
          'ColorSpace': const CosName('DeviceRGB'),
          'BitsPerComponent': const CosInteger(8),
          'Filter': const CosName('DCTDecode'),
          'Length': CosInteger(raster.jpegBytes.length),
        }),
        raster.jpegBytes,
      ));
      final content = latin1.encode(
          'q ${_format(width)} 0 0 ${_format(height)} 0 0 cm /La Do Q\n');
      final contentRef = updater.addObject(CosStream(
        CosDictionary({'Length': CosInteger(content.length)}),
        Uint8List.fromList(content),
      ));
      final box = CosArray([
        const CosInteger(0),
        const CosInteger(0),
        CosReal(width),
        CosReal(height),
      ]);
      final dict = page.dict;
      for (final key in const ['BleedBox', 'TrimBox', 'ArtBox', 'UserUnit']) {
        dict.entries.remove(key);
      }
      dict
        ..['MediaBox'] = box
        ..['CropBox'] = box
        ..['Rotate'] = const CosInteger(0)
        ..['Resources'] = CosDictionary({
          'XObject': CosDictionary({'La': imageRef}),
        })
        ..['Contents'] = contentRef;
      updater.markChanged(dict);
      count++;
    } on Object {
      warnings.add('An eligible line-art page was preserved because its '
          'rendered image was invalid or unsupported.');
    }
  }
  return PdfLineArtRasterizationStats(
    pagesRasterized: count,
    warnings: List.unmodifiable(warnings),
  );
}

bool _isComplexLineArt(PdfPage page) {
  if (page.rawContentLength < 64 * 1024 ||
      page.rawContentLength > 32 * 1024 * 1024 ||
      page.annotations.isNotEmpty ||
      page.dict.containsKey('Group') ||
      page.dict.containsKey('StructParents') ||
      page.dict.containsKey('UserUnit')) {
    return false;
  }
  final crop = page.cropBox;
  if (!crop.width.isFinite ||
      !crop.height.isFinite ||
      crop.width <= 0 ||
      crop.height <= 0 ||
      crop.width > 14400 ||
      crop.height > 14400) {
    return false;
  }

  var paths = 0;
  var painted = 0;
  var stateDepth = 0;
  var operations = 0;
  final pathOperators = const {'m', 'l', 'c', 'v', 'y', 'h', 're'};
  final segmentOperators = const {'l', 'c', 'v', 'y', 're'};
  final paintOperators = const {
    'S',
    's',
    'f',
    'F',
    'f*',
    'B',
    'B*',
    'b',
    'b*',
    'n'
  };
  final allowed = {
    ...pathOperators,
    ...paintOperators,
    'q',
    'Q',
    'cm',
    'w',
    'J',
    'j',
    'M',
    'd',
    'ri',
    'i',
    'G',
    'g',
    'RG',
    'rg',
    'K',
    'k',
  };
  final cursor = ContentStreamParser.cursor(page.contentBytes());
  ContentOperation? operation;
  while ((operation = cursor.nextOperation()) != null) {
    final op = operation!;
    if (++operations > 1000000 || !allowed.contains(op.operator)) {
      return false;
    }
    final name = op.operator;
    if (segmentOperators.contains(name)) paths++;
    if (paintOperators.contains(name)) painted++;
    if (name == 'q') {
      if (++stateDepth > 256) return false;
    } else if (name == 'Q' && --stateDepth < 0) {
      return false;
    }
  }
  return stateDepth == 0 && paths >= 10000 && painted > 0;
}

String _format(double value) {
  final rounded = (value * 1000000).round() / 1000000;
  return rounded.toString();
}
