import 'dart:typed_data';

import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_graphics/pdf_graphics.dart';

import 'image_decoder.dart';
import 'image_readback.dart';

/// Encodes [page] as a vector-print op stream (see [encodeVectorPrintPage])
/// using the app's full `dart:ui`-backed image decode, so baseline-JPEG
/// underlays - the one image class the pure-Dart path can't turn into pixels -
/// still reach the print stream.
///
/// This is the Windows/Linux vector-print entry point the print action calls:
/// the OS there has no native PDF-print API, so instead of rasterising every
/// page we hand the print system the page's own vector primitives (paths,
/// glyph outlines, selectable substituted text) plus decoded image rasters.
Future<Uint8List> encodePageForVectorPrinting(PdfPage page,
        {int? rotation, bool annotations = true}) =>
    encodeVectorPrintPage(
      page,
      rotation: rotation,
      annotations: annotations,
      decodeImages: _decodeVectorPrintImages,
    );

/// Il flusso di stampa vuole pixel RGBA premoltiplicati, non texture. Dove la
/// lettura passa dal thread raster (Windows e Linux con GLES, #1353) i pixel
/// restano sulla CPU. Ogni immagine diversa si decodifica una volta sola, anche
/// quando fallisce, e la sua texture si rilascia prima di passare alla
/// successiva invece di tenere una pagina di texture accanto agli RGBA.
/// Le immagini che non si decodificano si saltano (il codificatore le omette),
/// come fa il disegno a schermo.
Future<Map<PdfImageRequest, PdfDecodedPixels>> _decodeVectorPrintImages(
    CosDocument cos, List<PdfImageRequest> requests) async {
  final pixelsByKey = <Object, PdfDecodedPixels?>{};
  final out = <PdfImageRequest, PdfDecodedPixels>{};
  for (final request in requests) {
    final key = pdfImageKey(request);
    if (!pixelsByKey.containsKey(key)) {
      pixelsByKey[key] = await _printPixels(cos, request, key);
    }
    final pixels = pixelsByKey[key];
    if (pixels != null) out[request] = pixels;
  }
  return out;
}

Future<PdfDecodedPixels?> _printPixels(
    CosDocument cos, PdfImageRequest request, Object key) async {
  if (readbackNeedsRasterCopy) {
    try {
      final pixels = await decodePortablePrintPixels(cos, request);
      if (pixels != null) return pixels;
    } on Exception {
      // come decodeImages: un'immagine rotta non ferma la stampa
      return null;
    }
  }

  // I JPEG RGB richiedono ancora il codec della piattaforma. Le maschere si
  // fondono prima della lettura, perche' nessun CanvasPdfDevice le comporra'.
  final images =
      await decodeImages(cos, [request], deferSimpleDctSoftMasks: false);
  final image = images[key];
  if (image == null) return null;
  try {
    final data = await readDecodedImageBytes(image);
    if (data == null) return null;
    return PdfDecodedPixels(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      image.width,
      image.height,
    );
  } finally {
    disposePdfDecodedImage(image);
  }
}
