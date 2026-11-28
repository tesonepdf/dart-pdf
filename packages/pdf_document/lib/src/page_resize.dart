part of 'editor.dart';

/// Come [PdfPageResizing.resizePages] adatta il contenuto di una pagina alla
/// nuova carta.
enum PdfPageResizeMode {
  /// Scala la parte visibile della pagina in modo uniforme perche' entri
  /// nella nuova misura, tiene le proporzioni e la centra: l'"adatta al
  /// foglio" della stampa. Non si perde niente; se cambiano le proporzioni
  /// restano dei margini.
  scaleToFit,

  /// Lascia il contenuto alla sua misura e lo centra sulla carta nuova:
  /// ingrandendo la pagina si aggiungono margini, rimpicciolendola si
  /// tagliano i bordi.
  keepContentSize,
}

/// Cambiare la misura della carta di una pagina.
extension PdfPageResizing on PdfEditor {
  /// Porta le pagine [indices] a [width] x [height] punti **come la pagina e'
  /// mostrata**: per una pagina girata di 90 o 270 gradi da /Rotate la
  /// larghezza corre lungo la sua altezza non ruotata, cosi' "A4 orizzontale"
  /// vuol dire la stessa cosa su ogni pagina, comunque sia girata.
  ///
  /// L'area visibile della pagina (il suo crop box) si porta sulla carta nuova
  /// secondo [mode] e si centra. I flussi del contenuto restano identici byte
  /// per byte: un avvio `q cm ... re W n` e una chiusura `Q` li avvolgono e
  /// tagliano sul vecchio crop box, cosi' quello che era fuori vista resta
  /// nascosto. Il media box nuovo parte dall'origine e il crop box diventa
  /// uguale; /BleedBox, /TrimBox e /ArtBox seguono il contenuto e si limitano
  /// alla carta (si tolgono se non ne resta niente).
  ///
  /// Le annotazioni seguono il contenuto: /Rect e gli elenchi di punti che lo
  /// accompagnano (/QuadPoints, /InkList, /L, /Vertices, /CL, /RD, le zone e i
  /// tratti dei fumetti) passano per la stessa trasformazione, e siccome e'
  /// uniforme l'adattamento BBox -> /Rect (§12.5.5) disegna gli aspetti
  /// esistenti scalati esattamente. Le destinazioni esplicite che puntano in
  /// una pagina ridimensionata tengono le vecchie coordinate: su una pagina
  /// scalata possono finire un po' fuori.
  ///
  /// Una pagina la cui area visibile e' gia' della misura chiesta, all'origine,
  /// non si tocca.
  void resizePages(
    Iterable<int> indices,
    double width,
    double height, {
    PdfPageResizeMode mode = PdfPageResizeMode.scaleToFit,
  }) {
    if (!(width > 0 && height > 0) || !width.isFinite || !height.isFinite) {
      throw ArgumentError('le dimensioni della pagina devono essere positive '
          '($width x $height)');
    }
    final count = document.pageCount;
    final targets = {...indices};
    for (final i in targets) {
      RangeError.checkValidIndex(i, null, 'indices', count);
    }
    final changed = <int>[];
    for (final i in targets) {
      if (_resizePage(i, width, height, mode)) changed.add(i);
    }
    if (changed.isEmpty) return;
    document.invalidatePageCache();
    _markContent(changed);
    _markAnnotations(changed);
  }

  bool _resizePage(
    int index,
    double width,
    double height,
    PdfPageResizeMode mode,
  ) {
    final page = document.page(index);
    final quarter = page.rotation % 180 != 0;
    // la misura nello spazio proprio della pagina, non ruotato
    final w = quarter ? height : width;
    final h = quarter ? width : height;
    final from = page.cropBox;
    final media = page.mediaBox;
    const epsilon = 1e-3;
    bool near(double a, double b) => (a - b).abs() < epsilon;
    if (near(from.left, 0) &&
        near(from.bottom, 0) &&
        near(from.width, w) &&
        near(from.height, h) &&
        near(media.left, 0) &&
        near(media.bottom, 0) &&
        near(media.width, w) &&
        near(media.height, h)) {
      return false;
    }
    if (from.width <= 0 || from.height <= 0) return false;

    final scale = switch (mode) {
      PdfPageResizeMode.scaleToFit => math.min(w / from.width, h / from.height),
      PdfPageResizeMode.keepContentSize => 1.0,
    };
    final dx = (w - from.width * scale) / 2 - from.left * scale;
    final dy = (h - from.height * scale) / 2 - from.bottom * scale;
    double mapX(double x) => x * scale + dx;
    double mapY(double y) => y * scale + dy;
    PdfRect mapRect(PdfRect r) =>
        PdfRect(mapX(r.left), mapY(r.bottom), mapX(r.right), mapY(r.top));

    // sei decimali: i tre di ContentWriter.fmt sbaglierebbero il fattore di
    // scala di circa 0,3 punti su una pagina intera
    String f(double v) {
      if (v == v.roundToDouble() && v.abs() < 1e9) return '${v.toInt()}';
      var s = v.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
      return s == '-0' ? '0' : s;
    }

    final dict = page.dict;
    final cos = document.cos;

    // contenuto: avvolto, mai riscritto
    final existing = dict['Contents'];
    final items = switch (cos.resolve(existing)) {
      CosArray(:final items) => items,
      CosStream() => <CosObject>[existing!],
      _ => <CosObject>[],
    };
    final prologue = _updater.addObject(PdfContentEditing._stream(
      'q ${f(scale)} 0 0 ${f(scale)} ${f(dx)} ${f(dy)} cm '
      '${f(from.left)} ${f(from.bottom)} ${f(from.width)} ${f(from.height)} '
      're W n\n',
    ));
    final epilogue = _updater.addObject(PdfContentEditing._stream('\nQ\n'));
    dict['Contents'] = CosArray([prologue, ...items, epilogue]);

    // riquadri
    final paper = PdfRect(0, 0, w, h);
    dict['MediaBox'] = _rectArray(paper);
    dict['CropBox'] = _rectArray(paper);
    for (final key in const ['BleedBox', 'TrimBox', 'ArtBox']) {
      final box = pdfRectFrom(cos, dict[key]);
      if (box == null) continue;
      final moved = mapRect(box).intersect(paper);
      if (moved.width > 0 && moved.height > 0) {
        dict[key] = _rectArray(moved);
      } else {
        dict.entries.remove(key);
      }
    }
    _updater.markChanged(dict);

    // le annotazioni seguono il contenuto
    final seen = Set<CosDictionary>.identity();
    for (final annotation in page.annotations) {
      final a = annotation.dict;
      if (!seen.add(a)) continue;
      final rect = pdfRectFrom(cos, a['Rect']);
      if (rect != null) a['Rect'] = _rectArray(mapRect(rect));
      for (final key in const [
        'QuadPoints',
        'L',
        'Vertices',
        'CL',
        kPdfCalloutRegionKey,
      ]) {
        final mapped = _mapPoints(a[key], mapX, mapY);
        if (mapped != null) a[key] = mapped;
      }
      for (final key in const ['InkList', kPdfCalloutLeadersKey]) {
        final nested = cos.resolve(a[key]);
        if (nested is! CosArray) continue;
        a[key] = CosArray([
          for (final stroke in nested.items)
            _mapPoints(stroke, mapX, mapY) ?? stroke,
        ]);
      }
      // /RD sono distanze: si scalano soltanto
      final rd = _mapPoints(a['RD'], (v) => v * scale, (v) => v * scale);
      if (rd != null) a['RD'] = rd;
      _markAnnotationChanged(index, a);
    }
    return true;
  }
}
