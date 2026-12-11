import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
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

/// Candidate one-pixel scan strokes and the subset that passed strict checks.
class PdfScannedLineArtAnalysis {
  PdfScannedLineArtAnalysis._({
    required PdfDocument sourceDocument,
    required this.strokesDetected,
    required this.strokesNotReady,
    required List<String> warnings,
    required Map<int, List<_ScannedLineArtReplacement>> replacements,
  })  : warnings = List.unmodifiable(warnings),
        _replacements = replacements,
        _source = sourceDocument.cos,
        _sourceRevision = sourceDocument.cos.revision;

  final int strokesDetected;
  final int strokesNotReady;
  final List<String> warnings;
  final Map<int, List<_ScannedLineArtReplacement>> _replacements;
  final CosDocument _source;
  final int _sourceRevision;
}

/// Outcome of converting supported scan-like strokes into 1-bit image masks.
class PdfScannedLineArtConversion {
  const PdfScannedLineArtConversion({
    required this.strokesConverted,
    required this.strokesNotConverted,
    required this.warnings,
  });

  final int strokesConverted;
  final int strokesNotConverted;
  final List<String> warnings;
}

const _scannedLineArtMinStrokes = 1000;
const _scannedLineArtMaxContentBytes = 32 * 1024 * 1024;
const _scannedLineArtMaxMaskPixels = 16 * 1024 * 1024;
const _scannedLineArtMaxPaintWork = 32 * 1024 * 1024;

/// Finds long, consecutive runs of opaque, one-point grid-aligned strokes
/// that can be represented on an exact one-point image-mask grid.
///
/// The accepted page grammar is deliberately narrower than general PDF
/// graphics: only independent `m`/`l`/`S` strokes and black stroke-width
/// settings are accepted. Transforms, clipping, dashes, transparency, text,
/// forms, and other operators prevent conversion rather than being rewritten.
PdfScannedLineArtAnalysis analyzeScannedLineArt(PdfDocument document) {
  return _analyzeScannedLineArt(document, prepareReplacements: true);
}

/// Counts scan-like line-art strokes without building replacement masks.
///
/// This is intended for background preflight checks; the complete conversion
/// analysis can allocate large one-bit masks for qualifying runs.
int countScannedLineArtStrokesWithoutMasks(PdfDocument document) =>
    _analyzeScannedLineArt(document, prepareReplacements: false)
        .strokesDetected;

PdfScannedLineArtAnalysis _analyzeScannedLineArt(
  PdfDocument document, {
  required bool prepareReplacements,
}) {
  final replacements = <int, List<_ScannedLineArtReplacement>>{};
  final warnings = <String>[];
  var detected = 0;
  var ready = 0;
  var bytesScanned = 0;

  for (var index = 0; index < document.pageCount; index++) {
    final page = document.page(index);
    final rawLength = page.rawContentLength;
    if (rawLength <= 0) continue;
    if (rawLength > _scannedLineArtMaxContentBytes ||
        bytesScanned + rawLength > 64 * 1024 * 1024) {
      warnings.add('Line-art analysis skipped page ${index + 1} because its '
          'content exceeds the safety limit.');
      continue;
    }
    bytesScanned += rawLength;

    try {
      final content = _decodedPageContent(page);
      if (content.length > _scannedLineArtMaxContentBytes) {
        warnings.add('Line-art analysis skipped page ${index + 1} because its '
            'decoded content exceeds the safety limit.');
        continue;
      }
      final scan = _scanPageForLineArt(content);
      final candidateRuns = scan.runs.where(_isScannedLineArtRun).toList();
      warnings.add(
        'Line-art trace page ${index + 1}: ${scan.runs.length} run(s), '
        '${scan.runs.fold<int>(0, (total, run) => total + run.strokes.length)} '
        'stroke(s), ${candidateRuns.length} candidate run(s).',
      );
      detected += candidateRuns.fold<int>(
          0, (total, run) => total + run.strokes.length);
      final pageIsSafe = page.annotations.isEmpty &&
          !page.dict.containsKey('Group') &&
          !page.dict.containsKey('StructParents') &&
          !page.dict.containsKey('UserUnit') &&
          !scan.hasUnsupportedOperations;
      if (!pageIsSafe || !prepareReplacements) continue;

      final pageReplacements = <_ScannedLineArtReplacement>[];
      for (final run in candidateRuns) {
        final replacement = _replacementForRun(run);
        if (replacement != null) pageReplacements.add(replacement);
      }
      if (pageReplacements.isNotEmpty) {
        replacements[index] = List.unmodifiable(pageReplacements);
        ready += pageReplacements.fold<int>(
            0, (total, replacement) => total + replacement.strokes);
      }
    } on CosParseException {
      warnings.add('Line-art content on page ${index + 1} could not be '
          'parsed safely and was preserved.');
    } on FormatException {
      warnings.add('Line-art content on page ${index + 1} could not be '
          'parsed safely and was preserved.');
    }
  }

  final unconverted = detected - ready;
  if (unconverted > 0) {
    warnings.add('$unconverted scan-like line-art stroke(s) were not '
        'converted because they did not meet the safe mask criteria.');
  }
  return PdfScannedLineArtAnalysis._(
    sourceDocument: document,
    strokesDetected: detected,
    strokesNotReady: unconverted,
    warnings: warnings,
    replacements: replacements,
  );
}

/// Replaces only the accepted byte spans and adds one image-mask resource per
/// converted run. All other decoded content bytes remain unchanged.
PdfScannedLineArtConversion convertScannedLineArt(
  PdfDocument document,
  PdfScannedLineArtAnalysis analysis,
) {
  if (!identical(document.cos, analysis._source) ||
      document.cos.revision != analysis._sourceRevision) {
    throw StateError('Line-art analysis no longer matches this document.');
  }
  final updater = CosIncrementalUpdater(document.cos);
  final warnings = <String>[...analysis.warnings];
  var converted = 0;

  for (final entry in analysis._replacements.entries) {
    final page = document.page(entry.key);
    final content = _decodedPageContent(page);
    final resources = CosDictionary({...page.resources.entries});
    final existingXObjects = document.cos.resolve(resources['XObject']);
    if (existingXObjects is! CosNull && existingXObjects is! CosDictionary) {
      warnings.add('Line-art on page ${entry.key + 1} was preserved because '
          'its XObject resources are malformed.');
      continue;
    }
    final xObjects = CosDictionary({
      if (existingXObjects is CosDictionary) ...existingXObjects.entries,
    });
    final output = BytesBuilder(copy: false);
    var copiedUntil = 0;
    var nameIndex = 0;

    for (final replacement in entry.value) {
      if (replacement.startOffset < copiedUntil ||
          replacement.endOffset > content.length) {
        throw StateError('Line-art replacement span is outside its content.');
      }
      output.add(Uint8List.sublistView(
          content, copiedUntil, replacement.startOffset));
      String name;
      do {
        name = 'DartLineMask$nameIndex';
        nameIndex++;
      } while (xObjects.containsKey(name));
      final mask = replacement.compressedMask;
      final imageRef = updater.addObject(CosStream(
        CosDictionary({
          'Type': const CosName('XObject'),
          'Subtype': const CosName('Image'),
          'Width': CosInteger(replacement.width),
          'Height': CosInteger(replacement.height),
          'ImageMask': const CosBoolean(true),
          'BitsPerComponent': const CosInteger(1),
          'Decode': CosArray([
            const CosInteger(1),
            const CosInteger(0),
          ]),
          'Filter': const CosName('FlateDecode'),
          'Length': CosInteger(mask.length),
        }),
        mask,
      ));
      xObjects[name] = imageRef;
      output.add(latin1.encode(
          'q 0 g ${replacement.width} 0 0 ${replacement.height} '
          '${_format(replacement.left.toDouble())} '
          '${_format(replacement.bottom.toDouble())} cm '
          '/$name Do Q'));
      copiedUntil = replacement.endOffset;
      converted += replacement.strokes;
    }
    output.add(Uint8List.sublistView(content, copiedUntil));
    final rewrittenContent = output.takeBytes();
    resources['XObject'] = xObjects;
    page.dict
      ..['Resources'] = resources
      ..['Contents'] = updater.addObject(CosStream(
        CosDictionary({'Length': CosInteger(rewrittenContent.length)}),
        rewrittenContent,
      ));
    updater.markChanged(page.dict);
  }

  return PdfScannedLineArtConversion(
    strokesConverted: converted,
    strokesNotConverted: analysis.strokesDetected - converted,
    warnings: List.unmodifiable(warnings),
  );
}

class _ScannedLineArtScan {
  const _ScannedLineArtScan({
    required this.runs,
    required this.hasUnsupportedOperations,
  });

  final List<_ScannedLineArtRun> runs;
  final bool hasUnsupportedOperations;
}

class _ScannedLineArtStroke {
  const _ScannedLineArtStroke(this.x1, this.y1, this.x2, this.y2);

  final double x1;
  final double y1;
  final double x2;
  final double y2;
}

class _ScannedLineArtRun {
  _ScannedLineArtRun({
    required this.startOffset,
    required this.endOffset,
    required this.width,
    required this.black,
  });

  final int startOffset;
  int endOffset;
  final double width;
  final bool black;
  final strokes = <_ScannedLineArtStroke>[];
}

class _ScannedLineArtReplacement {
  const _ScannedLineArtReplacement({
    required this.startOffset,
    required this.endOffset,
    required this.width,
    required this.height,
    required this.left,
    required this.bottom,
    required this.strokes,
    required this.compressedMask,
  });

  final int startOffset;
  final int endOffset;
  final int width;
  final int height;
  final int left;
  final int bottom;
  final int strokes;
  final Uint8List compressedMask;
}

class _ScannedLineArtPixelStroke {
  const _ScannedLineArtPixelStroke(this.x1, this.y1, this.x2, this.y2);

  final int x1;
  final int y1;
  final int x2;
  final int y2;
}

_ScannedLineArtScan _scanPageForLineArt(Uint8List content) {
  final runs = <_ScannedLineArtRun>[];
  final cursor = ContentStreamParser.cursor(content, operationLimit: 1000000);
  var unsupported = false;
  var pathState = 0;
  ContentOperation? move;
  ContentOperation? line;
  var moveStart = 0;
  var lineWidth = 1.0;
  var black = true;
  _ScannedLineArtRun? run;

  void finishRun() {
    final current = run;
    if (current != null) runs.add(current);
    run = null;
  }

  void invalidatePath() {
    if (pathState != 0) {
      pathState = 0;
      move = null;
      line = null;
      unsupported = true;
    }
  }

  ContentOperation? operation;
  while ((operation = cursor.nextOperation()) != null) {
    final current = operation!;
    final start = cursor.operationStartOffset;
    final end = cursor.operationEndOffset;
    if (pathState == 0 &&
        current.operator == 'm' &&
        _numericOperands(current, 2) != null) {
      move = current;
      moveStart = start;
      pathState = 1;
      continue;
    }
    if (pathState == 1 &&
        current.operator == 'l' &&
        _numericOperands(current, 2) != null) {
      line = current;
      pathState = 2;
      continue;
    }
    if (pathState == 2 &&
        current.operator == 'S' &&
        current.operands.isEmpty) {
      final from = _numericOperands(move!, 2)!;
      final to = _numericOperands(line!, 2)!;
      final stroke = _ScannedLineArtStroke(
          from[0].toDouble(),
          from[1].toDouble(),
          to[0].toDouble(),
          to[1].toDouble());
      run ??= _ScannedLineArtRun(
        startOffset: moveStart,
        endOffset: end,
        width: lineWidth,
        black: black,
      );
      run!.endOffset = end;
      run!.strokes.add(stroke);
      pathState = 0;
      move = null;
      line = null;
      continue;
    }

    if (pathState != 0) invalidatePath();
    finishRun();
    if (current.operator == 'w') {
      final values = _numericOperands(current, 1);
      if (values == null ||
          !values.single.isFinite ||
          values.single < 0) {
        unsupported = true;
      } else {
        lineWidth = values.single.toDouble();
      }
    } else if (current.operator == 'G' ||
        current.operator == 'RG' ||
        current.operator == 'K') {
      final count = current.operator == 'G'
          ? 1
          : current.operator == 'RG'
              ? 3
              : 4;
      final values = _numericOperands(current, count);
      if (values == null || values.any((value) => !value.isFinite)) {
        unsupported = true;
      } else {
        black = current.operator == 'G'
            ? values.single == 0
            : current.operator == 'RG'
                ? values.every((value) => value == 0)
                : values[0] == 0 &&
                    values[1] == 0 &&
                    values[2] == 0 &&
                    values[3] == 1;
      }
    } else {
      unsupported = true;
    }
  }
  if (pathState != 0 ||
      !cursor.isFinished ||
      cursor.operationCount >= 1000000) {
    unsupported = true;
  }
  finishRun();
  return _ScannedLineArtScan(
    runs: runs,
    hasUnsupportedOperations: unsupported,
  );
}

bool _isScannedLineArtRun(_ScannedLineArtRun run) {
  if (run.strokes.length < _scannedLineArtMinStrokes ||
      run.width != 1 ||
      !run.black) {
    return false;
  }
  var axisAligned = 0;
  var gridAligned = 0;
  for (final stroke in run.strokes) {
    if (_isAxisAlignedStroke(stroke)) axisAligned++;
    if (_isGridAlignedStroke(stroke)) gridAligned++;
  }
  final axisRatio = axisAligned / run.strokes.length;
  final gridRatio = gridAligned / run.strokes.length;
  return axisRatio >= 0.95 || gridRatio >= 0.95;
}

bool _isAxisAlignedStroke(_ScannedLineArtStroke stroke) {
  final vertical = (stroke.x1 - stroke.x2).abs() <= 0.0001;
  final horizontal = (stroke.y1 - stroke.y2).abs() <= 0.0001;
  return vertical != horizontal;
}

bool _isGridAlignedStroke(_ScannedLineArtStroke stroke) {
  final vertical = (stroke.x1 - stroke.x2).abs() <= 0.0001;
  final horizontal = (stroke.y1 - stroke.y2).abs() <= 0.0001;
  if (vertical) {
    return _pixelCenter(stroke.x1) != null &&
        _pixelBoundary(stroke.y1) != null &&
        _pixelBoundary(stroke.y2) != null;
  }
  if (horizontal) {
    return _pixelCenter(stroke.y1) != null &&
        _pixelBoundary(stroke.x1) != null &&
        _pixelBoundary(stroke.x2) != null;
  }
  return _pixelCenter(stroke.x1) != null &&
      _pixelCenter(stroke.y1) != null &&
      _pixelCenter(stroke.x2) != null &&
      _pixelCenter(stroke.y2) != null;
}

List<num>? _numericOperands(ContentOperation operation, int count) {
  final numbers = operation.numberOperands;
  if (numbers != null) return numbers.length == count ? numbers : null;
  final operands = operation.operands;
  if (operands.length != count) return null;
  final values = <num>[];
  for (final operand in operands) {
    if (operand is CosInteger) {
      values.add(operand.value);
    } else if (operand is CosReal) {
      values.add(operand.value);
    } else {
      return null;
    }
  }
  return values;
}

_ScannedLineArtReplacement? _replacementForRun(_ScannedLineArtRun run) {
  if (run.strokes.length < _scannedLineArtMinStrokes ||
      run.width != 1 ||
      !run.black) {
    return null;
  }

  int? minX;
  int? maxX;
  int? minY;
  int? maxY;
  final pixelStrokes = <_ScannedLineArtPixelStroke>[];
  var paintWork = 0;

  for (final stroke in run.strokes) {
    final vertical = (stroke.x1 - stroke.x2).abs() <= 0.0001;
    final horizontal = (stroke.y1 - stroke.y2).abs() <= 0.0001;
    if (vertical && horizontal) return null;

    if (vertical) {
      final x = _pixelCenter(stroke.x1);
      final y1 = _pixelBoundary(stroke.y1);
      final y2 = _pixelBoundary(stroke.y2);
      if (x == null || y1 == null || y2 == null || y1 == y2) return null;
      final lowY = y1 < y2 ? y1 : y2;
      final highY = y1 > y2 ? y1 : y2;
      pixelStrokes.add(_ScannedLineArtPixelStroke(x, lowY, x, highY - 1));
    } else {
      if (horizontal) {
        final y = _pixelCenter(stroke.y1);
        final x1 = _pixelBoundary(stroke.x1);
        final x2 = _pixelBoundary(stroke.x2);
        if (y == null || x1 == null || x2 == null || x1 == x2) return null;
        final lowX = x1 < x2 ? x1 : x2;
        final highX = x1 > x2 ? x1 : x2;
        pixelStrokes
            .add(_ScannedLineArtPixelStroke(lowX, y, highX - 1, y));
      } else {
        final x1 = _pixelCenter(stroke.x1);
        final y1 = _pixelCenter(stroke.y1);
        final x2 = _pixelCenter(stroke.x2);
        final y2 = _pixelCenter(stroke.y2);
        if (x1 == null || y1 == null || x2 == null || y2 == null) {
          return null;
        }
        pixelStrokes.add(_ScannedLineArtPixelStroke(x1, y1, x2, y2));
      }
    }
    final pixelStroke = pixelStrokes.last;
    final dx = (pixelStroke.x2 - pixelStroke.x1).abs();
    final dy = (pixelStroke.y2 - pixelStroke.y1).abs();
    paintWork += (dx > dy ? dx : dy) + 1;
    if (paintWork > _scannedLineArtMaxPaintWork) return null;
    final strokeMinX =
        pixelStroke.x1 < pixelStroke.x2 ? pixelStroke.x1 : pixelStroke.x2;
    final strokeMaxX =
        (pixelStroke.x1 > pixelStroke.x2 ? pixelStroke.x1 : pixelStroke.x2) + 1;
    final strokeMinY =
        pixelStroke.y1 < pixelStroke.y2 ? pixelStroke.y1 : pixelStroke.y2;
    final strokeMaxY =
        (pixelStroke.y1 > pixelStroke.y2 ? pixelStroke.y1 : pixelStroke.y2) + 1;
    minX = minX == null || strokeMinX < minX ? strokeMinX : minX;
    maxX = maxX == null || strokeMaxX > maxX ? strokeMaxX : maxX;
    minY = minY == null || strokeMinY < minY ? strokeMinY : minY;
    maxY = maxY == null || strokeMaxY > maxY ? strokeMaxY : maxY;
  }

  final left = minX!;
  final right = maxX!;
  final bottom = minY!;
  final top = maxY!;
  final width = right - left;
  final height = top - bottom;
  final area = width * height;
  if (width <= 0 ||
      height <= 0 ||
      width > 14400 ||
      height > 14400 ||
      area > _scannedLineArtMaxMaskPixels) {
    return null;
  }
  final mask = Uint8List((area + 7) >> 3);
  var occupied = 0;
  void paint(int x, int y) {
    final row = top - 1 - y;
    final pixel = row * width + x - left;
    final byteIndex = pixel >> 3;
    final bit = 1 << (7 - (pixel & 7));
    if ((mask[byteIndex] & bit) == 0) {
      mask[byteIndex] |= bit;
      occupied++;
    }
  }

  for (final stroke in pixelStrokes) {
    var x = stroke.x1;
    var y = stroke.y1;
    final dx = (stroke.x2 - stroke.x1).abs();
    final sx = stroke.x1 < stroke.x2 ? 1 : -1;
    final dy = -(stroke.y2 - stroke.y1).abs();
    final sy = stroke.y1 < stroke.y2 ? 1 : -1;
    var error = dx + dy;
    while (true) {
      paint(x, y);
      if (x == stroke.x2 && y == stroke.y2) break;
      final twiceError = 2 * error;
      if (twiceError >= dy) {
        error += dy;
        x += sx;
      }
      if (twiceError <= dx) {
        error += dx;
        y += sy;
      }
    }
  }
  if (occupied / area < 0.5) return null;
  return _ScannedLineArtReplacement(
    startOffset: run.startOffset,
    endOffset: run.endOffset,
    width: width,
    height: height,
    left: left,
    bottom: bottom,
    strokes: run.strokes.length,
    compressedMask: Uint8List.fromList(
        const ZLibEncoder().encodeBytes(mask, level: 9)),
  );
}

int? _pixelBoundary(double value) {
  if (!value.isFinite || value.abs() > 14400) return null;
  final rounded = value.round();
  return (value - rounded).abs() <= 0.0001 ? rounded : null;
}

int? _pixelCenter(double value) {
  if (!value.isFinite || value.abs() > 14400) return null;
  final rounded = (value - 0.5).round();
  return (value - (rounded + 0.5)).abs() <= 0.0001 ? rounded : null;
}

Uint8List _decodedPageContent(PdfPage page) {
  final contents = page.document.cos.resolve(page.dict['Contents']);
  if (contents is CosStream) {
    return page.document.cos.decodeStreamData(contents);
  }
  if (contents is! CosArray) return Uint8List(0);

  final parts = <Uint8List>[];
  for (final item in contents.items) {
    final stream = page.document.cos.resolve(item);
    if (stream is! CosStream) {
      throw const FormatException('Page content array contains a non-stream.');
    }
    parts.add(page.document.cos.decodeStreamData(stream));
  }
  final length = parts.fold<int>(
      0, (total, part) => total + part.length + (total == 0 ? 0 : 1));
  final joined = Uint8List(length);
  var offset = 0;
  for (final part in parts) {
    if (offset > 0) joined[offset++] = 0x0A;
    joined.setRange(offset, offset + part.length, part);
    offset += part.length;
  }
  return joined;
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
