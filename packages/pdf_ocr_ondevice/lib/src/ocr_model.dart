import 'package:flutter/foundation.dart';

/// One downloadable file that makes up an on-device OCR model - typically an
/// ONNX network or a character dictionary.
@immutable
class PdfOcrModelFile {
  const PdfOcrModelFile({
    required this.name,
    required this.url,
    this.sha256,
    this.sizeBytes,
  });

  /// The file's cache name (also its on-disk name under the model directory).
  final String name;

  /// Where the file is downloaded from.
  final Uri url;

  /// Optional lowercase hex SHA-256 of the file. When set, a download whose
  /// digest does not match is rejected (and the partial file deleted). When
  /// null, integrity is not checked - fine for a self-hosted bundle you
  /// control, but set it for anything you ship to users.
  final String? sha256;

  /// Optional expected size in bytes, used only to weight download progress
  /// before the server reports a `content-length`.
  final int? sizeBytes;
}

/// A complete on-device OCR model: a text-detection network, a
/// text-recognition network, the recognizer's character dictionary, and an
/// optional orientation classifier - the four pieces of a classic
/// detect-then-recognize OCR pipeline (PP-OCR family).
@immutable
class PdfOcrModel {
  const PdfOcrModel({
    required this.id,
    required this.displayName,
    required this.detection,
    required this.recognition,
    required this.dictionary,
    this.classification,
    this.description = '',
    this.languages = const ['en'],
    this.recognitionImageHeight = 48,
    this.detectionSideLimit = 4000,
    this.detectionMean = const [0.485, 0.456, 0.406],
    this.detectionStd = const [0.229, 0.224, 0.225],
  });

  /// A stable identifier - also the model's cache sub-directory name, so keep
  /// it filesystem-safe (letters, digits, `-`, `_`).
  final String id;

  /// A human-readable name shown in download UI.
  final String displayName;

  /// One-line description for UI / docs.
  final String description;

  /// ISO language codes the recognizer's dictionary covers (informational).
  final List<String> languages;

  /// The text-detection network (DB-style probability map output).
  final PdfOcrModelFile detection;

  /// The text-recognition network (CRNN/CTC-style logits output).
  final PdfOcrModelFile recognition;

  /// The recognizer's character dictionary (one token per line).
  final PdfOcrModelFile dictionary;

  /// Optional angle classifier (0/180) - omitted by default.
  final PdfOcrModelFile? classification;

  /// The fixed input height the recognizer expects (PP-OCRv5 = 48).
  final int recognitionImageHeight;

  /// Detection resizes the page so its longest side is at most this many
  /// pixels (rounded to a multiple of 32). Higher = more accurate on small
  /// type, slower. 4000 is PaddleOCR's own cap for PP-OCRv5 (`max_side_limit`);
  /// PP-OCRv5's pipeline otherwise runs detection at the raster's own size,
  /// and squeezing a page into a smaller budget (the old 960) shrinks small
  /// print below what the detector can separate - a label fuses with the
  /// symbol beside it and the line reads as garbage.
  final int detectionSideLimit;

  /// Per-channel normalization mean (RGB) for the detection input.
  final List<double> detectionMean;

  /// Per-channel normalization standard deviation (RGB) for the detection
  /// input.
  final List<double> detectionStd;

  /// Every file this model needs downloaded, detection first (so progress
  /// counts them in a stable order).
  List<PdfOcrModelFile> get files => [
        detection,
        recognition,
        dictionary,
        if (classification != null) classification!,
      ];

  /// The summed [PdfOcrModelFile.sizeBytes] when every file declares one,
  /// else null.
  int? get approxSizeBytes {
    var total = 0;
    for (final f in files) {
      final s = f.sizeBytes;
      if (s == null) return null;
      total += s;
    }
    return total;
  }
}

/// Built-in model descriptors.
///
/// The default bundle is kept with this repository and downloaded to the
/// device's local model cache. To use a different model, supply your own
/// [PdfOcrModel] (any URLs + SHA-256s) via [PdfOcrModelManager] /
/// [OnDeviceOcrEngine].
abstract final class PdfOcrModels {
  PdfOcrModels._();

  /// Base URL the default bundle's files hang off. Override the whole model
  /// to point elsewhere.
  static final Uri _defaultBundleBase = Uri.parse(
    'https://raw.githubusercontent.com/tesonepdf/dart-pdf/main/packages/pdf_ocr_ondevice/assets/ocr/',
  );

  /// PP-OCRv6 *medium* (~34.5M parameters, ~139 MB): the precise tier. The
  /// files are PaddlePaddle's own ONNX exports, pinned to a revision; the
  /// dictionary is the `character_dict` of the recognizer's `inference.yml`.
  static final PdfOcrModel ppOcrV6Medium = PdfOcrModel(
    id: 'pp-ocrv6-medium',
    displayName: 'PP-OCRv6 medium',
    description: 'Precise on-device OCR (PaddleOCR PP-OCRv6 medium).',
    languages: const ['it', 'en'],
    detectionSideLimit: 3200,
    detection: PdfOcrModelFile(
      name: 'det.onnx',
      url: Uri.parse('https://huggingface.co/PaddlePaddle/'
          'PP-OCRv6_medium_det_onnx/resolve/'
          '61323801669c338b7891481ec7bac61ce31b576a/inference.onnx'),
      sha256:
          'eb13b44b25bb36f89528b68720af8a61d9cf381176107f465db1757b65d086e1',
      sizeBytes: 62032837,
    ),
    recognition: PdfOcrModelFile(
      name: 'rec.onnx',
      url: Uri.parse('https://huggingface.co/PaddlePaddle/'
          'PP-OCRv6_medium_rec_onnx/resolve/'
          '50c7eacafc52fa7bcf4194e8cd08e46f8558504b/inference.onnx'),
      sha256:
          '9c09abf0957f7968c7586464b7397b84ad2387a0497a351af40e9acc71b673ba',
      sizeBytes: 76554979,
    ),
    dictionary: PdfOcrModelFile(
      name: 'rec.yml',
      url: Uri.parse('https://huggingface.co/PaddlePaddle/'
          'PP-OCRv6_medium_rec_onnx/resolve/'
          '50c7eacafc52fa7bcf4194e8cd08e46f8558504b/inference.yml'),
      sha256:
          '991b700facf5b50a7de193468207d5f4255b538dde0d312ae3b7c7a9b6873129',
    ),
  );

  /// PP-OCRv5 *mobile* - the small (~5M-parameter, ~21 MB total) classic
  /// detect+recognize pipeline. Runs on CPU on every supported platform; the
  /// recommended offline default. Multilingual dictionary (CJK + Latin), so
  /// it reads English/Latin scans out of the box.
  ///
  /// Files carry their `sha256`, so a corrupted or tampered download is
  /// rejected. The `.onnx` files are the official PaddlePaddle PP-OCRv5 mobile
  /// models converted to ONNX with `paddle2onnx`; the dictionary is the
  /// recognizer's character list. All Apache-2.0 (see the bundled
  /// `assets/ocr/NOTICE.txt` and package README for attribution).
  static final PdfOcrModel ppOcrV5Mobile = PdfOcrModel(
    id: 'pp-ocrv5-mobile',
    displayName: 'PP-OCRv5 mobile (multilingual)',
    description: 'Lightweight on-device OCR (PaddleOCR PP-OCRv5 mobile). '
        'Runs offline on CPU.',
    languages: const ['en'],
    detection: PdfOcrModelFile(
      name: 'det.onnx',
      url: _defaultBundleBase.resolve('PP-OCRv5_mobile_det.onnx'),
      sha256:
          'd5de5df358366210d16419b9636a2fc1efa5d7a20688f38a7869ec7b1a4f4f7d',
      sizeBytes: 4819576,
    ),
    recognition: PdfOcrModelFile(
      name: 'rec.onnx',
      url: _defaultBundleBase.resolve('PP-OCRv5_mobile_rec.onnx'),
      sha256:
          '0030c6b05fbe29b07a93701503938d637efe7423325e2efb2bd7c8f220d40a8d',
      sizeBytes: 16557298,
    ),
    dictionary: PdfOcrModelFile(
      name: 'dict.txt',
      url: _defaultBundleBase.resolve('ppocrv5_dict.txt'),
      sha256:
          'd1979e9f794c464c0d2e0b70a7fe14dd978e9dc644c0e71f14158cdf8342af1b',
      sizeBytes: 74012,
    ),
  );
}
