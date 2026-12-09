import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;

/// Per i test: forza (true) o esclude (false) la copia sul thread raster.
/// Null segue la piattaforma.
@visibleForTesting
bool? debugForceRasterCopyReadback;

/// Vero dove leggere i pixel di un'immagine decodificata dal motore
/// (`instantiateImageCodec`, `decodeImageFromPixels`) farebbe lavorare sulla
/// GPU il thread IO mentre il thread raster continua a disegnare i frame.
///
/// Con Impeller su OpenGLES (Windows tramite ANGLE/Direct3D 11, Linux) i due
/// thread finiscono insieme sullo stesso contesto: crash nel driver o blocchi
/// su alcune macchine. Si evita copiando prima l'immagine in una nuova
/// immagine disegnata dal thread raster.
bool get readbackNeedsRasterCopy =>
    debugForceRasterCopyReadback ??
    (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux));

/// Legge i byte di [image] nel [format] dato senza far toccare la GPU al
/// thread IO.
///
/// Da usare al posto di `image.toByteData` per le immagini uscite da un
/// decodificatore del motore. Dove serve ([readbackNeedsRasterCopy]),
/// l'immagine viene prima disegnata 1:1 in un'immagine propria del thread
/// raster (stesso punto, nessuna scala, nessun filtro, fusione `src`), cosi'
/// ogni texel resta identico. Le immagini nate da `Picture.toImage` (le
/// pagine disegnate) sono gia' del raster e non ne hanno bisogno.
Future<ByteData?> readDecodedImageBytes(
  ui.Image image, {
  ui.ImageByteFormat format = ui.ImageByteFormat.rawRgba,
}) async {
  if (!readbackNeedsRasterCopy) return image.toByteData(format: format);
  final recorder = ui.PictureRecorder();
  final paint = ui.Paint()
    ..blendMode = ui.BlendMode.src
    ..filterQuality = ui.FilterQuality.none;
  ui.Canvas(recorder).drawImage(image, ui.Offset.zero, paint);
  final picture = recorder.endRecording();
  ui.Image? rasterCopy;
  try {
    rasterCopy = await picture.toImage(image.width, image.height);
    return await rasterCopy.toByteData(format: format);
  } finally {
    picture.dispose();
    rasterCopy?.dispose();
  }
}
