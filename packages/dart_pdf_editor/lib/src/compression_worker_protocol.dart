import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart';

/// Metadata travels as JSON while the PDF storage is transferred separately.
/// Keep a version on each envelope so mismatched cached workers fail clearly.
const compressionWorkerProtocolVersion = 4;

String compressionOptionsToJson(
  PdfCompressionOptions options, {
  Map<int, PdfCompressionRaster> lineArtRasters = const {},
  int protocolVersion = compressionWorkerProtocolVersion,
}) =>
    jsonEncode({
      'version': protocolVersion,
      'recompressStreams': options.recompressStreams,
      'removeUnusedResources': options.removeUnusedResources,
      'deduplicate': options.deduplicate,
      'subsetFonts': options.subsetFonts,
      'targetDpi': options.targetDpi,
      'jpegQuality': options.jpegQuality,
      'deflateLevel': options.deflateLevel,
      if (protocolVersion >= 2) ...{
        'rasterizeComplexLineArt': options.rasterizeComplexLineArt,
        'lineArtDpi': options.lineArtDpi,
      },
      if (protocolVersion >= 3)
        'convertScannedLineArt': options.convertScannedLineArt,
      'allowInvalidateSignatures': options.allowInvalidateSignatures,
      if (protocolVersion >= 2)
        'lineArtRasters': [
          for (final entry in lineArtRasters.entries)
            {
              'page': entry.key,
              'width': entry.value.width,
              'height': entry.value.height,
            },
        ],
    });

PdfCompressionOptions compressionOptionsFromJson(String json) {
  final values = _envelope(json, allowLegacy: true);
  final version = _version(values);
  if (version >= 2) compressionRasterManifestFromJson(json);
  final dpi = values['targetDpi'];
  if (dpi != null && dpi is! num) {
    throw const FormatException('Invalid compression targetDpi.');
  }
  return PdfCompressionOptions(
    recompressStreams: _field<bool>(values, 'recompressStreams'),
    removeUnusedResources: _field<bool>(values, 'removeUnusedResources'),
    deduplicate: _field<bool>(values, 'deduplicate'),
    subsetFonts: _field<bool>(values, 'subsetFonts'),
    targetDpi: (dpi as num?)?.toDouble(),
    jpegQuality: _field<int>(values, 'jpegQuality'),
    deflateLevel: _field<int>(values, 'deflateLevel'),
    rasterizeComplexLineArt:
        version >= 2 && _field<bool>(values, 'rasterizeComplexLineArt'),
    convertScannedLineArt:
        version >= 3 && _field<bool>(values, 'convertScannedLineArt'),
    lineArtDpi: version >= 2 ? _field<int>(values, 'lineArtDpi') : 300,
    allowInvalidateSignatures:
        _field<bool>(values, 'allowInvalidateSignatures'),
  );
}

List<PdfCompressionRasterInfo> compressionRasterManifestFromJson(String json) {
  final values = _envelope(json, allowLegacy: true);
  if (_version(values) < 2) return const [];
  final manifest = _field<List<dynamic>>(values, 'lineArtRasters');
  final output = <PdfCompressionRasterInfo>[];
  final pages = <int>{};
  for (final item in manifest) {
    if (item is! Map<String, dynamic>) {
      throw const FormatException('Invalid line-art raster manifest.');
    }
    final page = _field<int>(item, 'page');
    final width = _field<int>(item, 'width');
    final height = _field<int>(item, 'height');
    if (page < 0 ||
        width <= 0 ||
        height <= 0 ||
        width * height > 16000000 ||
        !pages.add(page)) {
      throw const FormatException('Invalid line-art raster dimensions.');
    }
    output.add(PdfCompressionRasterInfo(page, width, height));
  }
  return output;
}

class PdfCompressionRasterInfo {
  const PdfCompressionRasterInfo(this.page, this.width, this.height);

  final int page;
  final int width;
  final int height;
}

String compressionReportToJson(PdfCompressionResult result) => jsonEncode({
      'version': compressionWorkerProtocolVersion,
      'bytesBefore': result.bytesBefore,
      'bytesAfter': result.bytesAfter,
      'objectsBefore': result.objectsBefore,
      'objectsAfter': result.objectsAfter,
      'streamsDeflated': result.streamsDeflated,
      'compacted': result.compacted,
      'resourcesRemoved': result.resourcesRemoved,
      'duplicatesRemoved': result.duplicatesRemoved,
      'fontsSubset': result.fontsSubset,
      'imagesRecompressed': result.imagesRecompressed,
      'pagesRasterized': result.pagesRasterized,
      'lineArtStrokesConverted': result.lineArtStrokesConverted,
      'unconvertedLineArtStrokes': result.unconvertedLineArtStrokes,
      'steps': [
        for (final step in result.steps)
          {
            'kind': step.kind.name,
            'bytesBefore': step.bytesBefore,
            'bytesAfter': step.bytesAfter,
          },
      ],
      'warnings': result.warnings,
    });

PdfCompressionResult compressionResultFromJson(Uint8List bytes, String json) {
  final values = _envelope(json, allowLegacy: true);
  final bytesAfter = _field<int>(values, 'bytesAfter');
  if (bytesAfter != bytes.length) {
    throw const FormatException('Compression result length does not match.');
  }
  final steps = <PdfCompressionStep>[];
  for (final value in _field<List<dynamic>>(values, 'steps')) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid compression step.');
    }
    final name = _field<String>(value, 'kind');
    final matching =
        PdfCompressionKind.values.where((kind) => kind.name == name);
    if (matching.isEmpty) {
      throw FormatException('Unknown compression step: $name.');
    }
    steps.add(PdfCompressionStep(
      kind: matching.single,
      bytesBefore: _field<int>(value, 'bytesBefore'),
      bytesAfter: _field<int>(value, 'bytesAfter'),
    ));
  }
  final warnings = _field<List<dynamic>>(values, 'warnings');
  if (warnings.any((value) => value is! String)) {
    throw const FormatException('Invalid compression warnings.');
  }
  return PdfCompressionResult(
    bytes: bytes,
    bytesBefore: _field<int>(values, 'bytesBefore'),
    bytesAfter: bytesAfter,
    objectsBefore: _field<int>(values, 'objectsBefore'),
    objectsAfter: _field<int>(values, 'objectsAfter'),
    streamsDeflated: _field<int>(values, 'streamsDeflated'),
    compacted: _field<bool>(values, 'compacted'),
    resourcesRemoved: _field<int>(values, 'resourcesRemoved'),
    duplicatesRemoved: _field<int>(values, 'duplicatesRemoved'),
    fontsSubset: _field<int>(values, 'fontsSubset'),
    imagesRecompressed: _field<int>(values, 'imagesRecompressed'),
    pagesRasterized: values['pagesRasterized'] == null
        ? 0
        : _field<int>(values, 'pagesRasterized'),
    lineArtStrokesConverted: values['lineArtStrokesConverted'] == null
        ? 0
        : _field<int>(values, 'lineArtStrokesConverted'),
    unconvertedLineArtStrokes: values['unconvertedLineArtStrokes'] == null
        ? 0
        : _field<int>(values, 'unconvertedLineArtStrokes'),
    steps: steps,
    warnings: warnings.cast<String>(),
  );
}

Map<String, dynamic> _envelope(String json, {bool allowLegacy = false}) {
  final values = jsonDecode(json);
  if (values is! Map<String, dynamic> ||
      values['version'] is! int ||
      (values['version'] as int) < (allowLegacy ? 1 : 2) ||
      (values['version'] as int) > compressionWorkerProtocolVersion) {
    throw const FormatException('Unsupported compression worker protocol.');
  }
  return values;
}

int _version(Map<String, dynamic> values) => values['version'] as int;

T _field<T>(Map<String, dynamic> values, String name) {
  final value = values[name];
  if (value is! T) throw FormatException('Invalid compression $name.');
  return value;
}
