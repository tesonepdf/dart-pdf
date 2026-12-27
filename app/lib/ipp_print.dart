import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf_document/pdf_document.dart';

import 'ipp_client.dart';
import 'pwg_raster.dart';

/// Il valore IPP di `sides`.
String ippSides({required bool twoSided, required bool shortEdge}) => !twoSided
    ? 'one-sided'
    : shortEdge
        ? 'two-sided-short-edge'
        : 'two-sided-long-edge';

/// I fogli [pages] di [doc] in PWG Raster, per la stampante [info].
Future<Uint8List> renderPwg(
  PdfDocument doc,
  List<int> pages,
  IppPrinterInfo info, {
  required String sides,
}) async {
  // La risoluzione della stampante, disegnando al massimo a 300 dpi.
  final offered = info.resolutions;
  final dpi = offered.isEmpty || offered.contains(300)
      ? 300
      : offered.contains(600)
          ? 600
          : offered.first;
  final scale = dpi >= 600 ? 2 : 1;
  final color = info.rasterTypes.contains('srgb_8');
  final duplex = sides != 'one-sided';
  final tumble = sides == 'two-sided-short-edge';
  final encoded = <Uint8List>[];
  for (var n = 0; n < pages.length; n++) {
    var image = await PdfPageRenderer.renderImage(doc.page(pages[n]),
        pixelRatio: dpi / scale / 72);
    // La carta entra in verticale: le facciate orizzontali si girano.
    if (image.width > image.height) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..translate(image.height.toDouble(), 0)
        ..rotate(math.pi / 2)
        ..drawImage(image, ui.Offset.zero, ui.Paint());
      final picture = recorder.endRecording();
      final turned = await picture.toImage(image.height, image.width);
      picture.dispose();
      image.dispose();
      image = turned;
    }
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width, height = image.height;
    image.dispose();
    if (data == null) throw IppException('Non riesco a preparare la pagina');
    // Il retro del foglio va girato come chiede la stampante.
    var flipX = false, flipY = false;
    if (duplex && n.isOdd) {
      switch (info.sheetBack) {
        case 'flipped':
          tumble ? flipX = true : flipY = true;
        case 'rotated':
          if (!tumble) flipX = flipY = true;
        case 'manual-tumble':
          if (tumble) flipX = flipY = true;
      }
    }
    encoded.add(await compute(
        encodePwgPage,
        PwgPage(
          rgba: data.buffer.asUint8List(),
          width: width,
          height: height,
          scale: scale,
          dpi: dpi,
          color: color,
          duplex: duplex,
          tumble: tumble,
          totalPages: pages.length,
          flipX: flipX,
          flipY: flipY,
        )));
  }
  return pwgRasterDocument(encoded);
}

/// Stampa [sheets] (un PDF con una facciata per pagina) in un solo lavoro,
/// direttamente sulla stampante in rete [address].
Future<void> printOverIpp({
  required String address,
  required Uint8List sheets,
  required String title,
  required String sides,
}) async {
  final uri = IppClient.parseAddress(address);
  if (uri == null) throw IppException('indirizzo della stampante non valido');
  final client = IppClient(uri, timeout: const Duration(minutes: 3));
  try {
    final info = await client.printerInfo();
    final doc = PdfDocument.open(sheets);
    final Uint8List data;
    final String format;
    if (info.formats.isEmpty || info.supportsPdf) {
      data = sheets;
      format = 'application/pdf';
    } else if (info.supportsPwg) {
      data = await renderPwg(
          doc, List.generate(doc.pageCount, (i) => i), info,
          sides: sides);
      format = 'image/pwg-raster';
    } else {
      throw IppException('formati non supportati: ${info.formats.join(', ')}');
    }
    await client.printJob(data,
        format: format, jobName: title, sides: sides);
  } finally {
    client.close();
  }
}
