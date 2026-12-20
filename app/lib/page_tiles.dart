import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart';

// Esporta a tasselli: una pagina grande (un disegno, un manifesto) diventa un
// PDF nuovo con tanti fogli quanti sono i tasselli, da stampare e
// incollare. Ogni foglio è la pagina intera con l'area visibile ristretta al
// suo tassello: il contenuto non si riscrive e resta nitido a qualunque
// misura. I tasselli sono in ordine di lettura (da sinistra a destra, dalla
// riga in alto a quella in basso).

/// I rettangoli dei tasselli di [box] in [cols] colonne e [rows] righe, in
/// ordine di lettura, nello spazio della pagina (y verso l'alto).
List<PdfRect> tileRects(PdfRect box, int cols, int rows) {
  final w = box.width / cols, h = box.height / rows;
  return [
    for (var r = 0; r < rows; r++)
      for (var c = 0; c < cols; c++)
        PdfRect(
          box.left + c * w,
          box.top - (r + 1) * h,
          box.left + (c + 1) * w,
          box.top - r * h,
        ),
  ];
}

/// Un PDF nuovo con la pagina [pageIndex] di [document] divisa in
/// [cols] x [rows] tasselli, uno per foglio. Il documento non si tocca.
Uint8List pageToTilesPdf(
  PdfDocument document,
  int pageIndex,
  int cols,
  int rows,
) {
  if (cols < 1 || rows < 1 || cols * rows < 2 || cols * rows > 100) {
    throw ArgumentError('tasselli non validi: $cols x $rows');
  }
  RangeError.checkValidIndex(pageIndex, null, 'pageIndex', document.pageCount);
  final single = document.extractPages([pageIndex]);
  final editor = PdfEditor(PdfDocument.open(single));
  final total = cols * rows;
  for (var k = 1; k < total; k++) {
    // ogni copia viene da un documento a parte: appendPagesFrom rifiuta
    // quello su cui si sta lavorando
    editor.appendPagesFrom(PdfDocument.open(single), indices: [0], at: k);
  }
  final box = editor.document.page(0).cropBox;
  final turned = editor.document.page(0).rotation % 180 != 0;
  // sulla pagina girata di 90 o 270 gradi righe e colonne che si vedono
  // corrono al contrario rispetto allo spazio proprio della pagina
  final rects = tileRects(box, turned ? rows : cols, turned ? cols : rows);
  editor.cropPages({
    for (var i = 0; i < total; i++) i: rects[i],
  });
  return editor.save();
}

/// Come si divide: colonne e righe.
typedef TileSplit = ({int cols, int rows, String label});

/// Le divisioni proposte per una pagina larga [width] e alta [height]: due
/// fogli lungo il lato più lungo, 2 x 2 e 3 x 3.
List<TileSplit> tileSplitsFor(double width, double height) {
  final wide = width >= height;
  return [
    (
      cols: wide ? 2 : 1,
      rows: wide ? 1 : 2,
      label: '2 fogli',
    ),
    (cols: 2, rows: 2, label: '4 fogli (2 x 2)'),
    (cols: 3, rows: 3, label: '9 fogli (3 x 3)'),
  ];
}
