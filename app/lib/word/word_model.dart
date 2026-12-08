import 'dart:typed_data';

/// Modello di un documento Word per il convertitore interno: blocchi
/// (paragrafi e tabelle), pagina, e il rapporto di controllo.

enum WFamily { sans, serif, mono }

enum WAlign { left, center, right, justify }

class WRun {
  const WRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color = 0,
    this.size,
    this.family,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;

  /// Colore 0xRRGGBB.
  final int color;

  /// Corpo in punti; null = quello del documento.
  final double? size;
  final WFamily? family;
}

class WImage {
  const WImage(this.bytes, this.width, this.height, {this.floating = false});

  final Uint8List bytes;

  /// Dimensioni volute, in punti.
  final double width;
  final double height;

  /// Ancorata nel testo invece che in linea (si mette nel flusso).
  final bool floating;
}

class WBorder {
  const WBorder(this.width, this.color);

  final double width;
  final int color;
}

class WPara {
  WPara(
    this.runs, {
    this.images = const [],
    this.align = WAlign.left,
    this.left = 0,
    this.right = 0,
    this.first = 0,
    this.before = 0,
    this.after = 0,
    this.lineMult = 1.0,
    this.lineExact,
    this.lineAtLeast = false,
    this.marker,
    this.markerRun,
    this.pageBreakBefore = false,
    this.keepNext = false,
    this.tabs = const [],
    this.shade,
    this.emptySize,
  });

  final List<WRun> runs;
  final List<WImage> images;
  final WAlign align;

  /// Rientri in punti; [first] negativo = sporgente.
  final double left;
  final double right;
  final double first;
  final double before;
  final double after;

  /// Interlinea: moltiplicatore, oppure altezza fissa in punti.
  final double lineMult;
  final double? lineExact;
  final bool lineAtLeast;

  /// Segno dell'elenco (puntino, "1.", "a)"), con lo stile del suo testo.
  final String? marker;
  final WRun? markerRun;
  final bool pageBreakBefore;
  final bool keepNext;
  final List<double> tabs;
  final int? shade;

  /// Corpo del paragrafo vuoto (per l'altezza della riga).
  final double? emptySize;
}

class WCell {
  WCell(
    this.blocks, {
    this.span = 1,
    this.vmerge = 0,
    this.shade,
    this.width,
    this.top,
    this.left,
    this.bottom,
    this.right,
    this.padLeft = 5.4,
    this.padRight = 5.4,
    this.padTop = 0,
    this.padBottom = 0,
    this.vAlign = 0,
  });

  final List<Object> blocks;
  final int span;

  /// 0 = normale, 1 = inizio di celle unite in verticale, 2 = continuazione.
  final int vmerge;
  final int? shade;

  /// Larghezza indicata dalla cella, in punti (serve se manca la griglia).
  final double? width;
  WBorder? top;
  WBorder? left;
  WBorder? bottom;
  WBorder? right;
  final double padLeft;
  final double padRight;
  final double padTop;
  final double padBottom;

  /// 0 = in alto, 1 = al centro, 2 = in basso.
  final int vAlign;
}

class WRow {
  WRow(this.cells, {this.height, this.exact = false});

  final List<WCell> cells;
  final double? height;
  final bool exact;
}

class WTable {
  WTable(this.rows, this.colWidths, {this.indent = 0});

  final List<WRow> rows;
  final List<double> colWidths;
  final double indent;
}

class WSection {
  const WSection({
    this.width = 595.3,
    this.height = 841.9,
    this.top = 56.7,
    this.bottom = 56.7,
    this.left = 56.7,
    this.right = 56.7,
    this.header = 35.4,
    this.footer = 35.4,
  });

  final double width;
  final double height;
  final double top;
  final double bottom;
  final double left;
  final double right;
  final double header;
  final double footer;
}

class WDoc {
  WDoc(
    this.blocks, {
    this.section = const WSection(),
    this.header = const [],
    this.footer = const [],
    this.defaultSize = 11,
    this.defaultFamily = WFamily.sans,
  });

  final List<Object> blocks;
  final WSection section;
  final List<Object> header;
  final List<Object> footer;
  final double defaultSize;
  final WFamily defaultFamily;
}

/// Cosa c'era nel file e cosa e' finito nel PDF: serve a controllare che la
/// conversione rispecchi l'originale.
class WordReport {
  /// Elementi del file originale.
  int paragraphs = 0;
  int tables = 0;
  int images = 0;
  int words = 0;

  /// Caratteri (lettere e cifre) del file, e quanti ne ho ritrovati nel PDF.
  /// Si confrontano i caratteri e non le parole: chi legge il testo del PDF
  /// puo' unire o separare le parole in modo diverso dal file.
  int chars = 0;
  int charsPlaced = 0;
  final Map<int, int> sourceChars = {};

  /// Elementi trovati nel PDF.
  int tablesPlaced = 0;
  int imagesPlaced = 0;

  /// Immagini non leggibili (formati come EMF) e oggetti ancorati nel testo.
  int imagesSkipped = 0;
  int floating = 0;

  /// Note: cosa non e' stato riprodotto.
  final List<String> notes = [];

  double get coverage => chars == 0 ? 1.0 : (charsPlaced / chars).clamp(0.0, 1.0);

  /// Il PDF rispecchia il file: tutto il testo, tutte le tabelle, tutte le
  /// immagini leggibili.
  bool get reliable =>
      coverage >= 0.98 &&
      tablesPlaced >= tables &&
      imagesPlaced >= images - imagesSkipped;

  String get summary =>
      'testo ${(coverage * 100).toStringAsFixed(1)}% ($charsPlaced/$chars caratteri, $words parole), '
      'tabelle $tablesPlaced/$tables, immagini $imagesPlaced/$images'
      '${imagesSkipped > 0 ? ' ($imagesSkipped non leggibili)' : ''}'
      '${floating > 0 ? ', $floating oggetti ancorati messi nel flusso' : ''}';
}
