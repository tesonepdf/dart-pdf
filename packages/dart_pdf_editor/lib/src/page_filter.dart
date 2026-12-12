import 'package:pdf_document/pdf_document.dart';

/// Il criterio con cui il filtro sceglie le pagine.
enum PdfPageFilterKind {
  /// Nessun criterio: tutte le pagine (toglie il filtro).
  all,

  /// Le pagine scritte a mano, per esempio `1-3, 7, 10-`.
  range,

  /// Le pagine pari (2, 4, 6...).
  even,

  /// Le pagine dispari (1, 3, 5...).
  odd,

  /// Pagine con almeno un'annotazione (esclusi link e popup).
  withAnnotations,

  /// Pagine senza annotazioni (esclusi link e popup).
  withoutAnnotations,

  /// Pagine con note: testo, testo libero o annotazioni con un commento.
  withNotes,

  /// Pagine senza note.
  withoutNotes,

  /// Pagine con testo evidenziato, sottolineato, barrato o ondulato.
  withMarkup,

  /// Pagine con disegni a mano.
  withInk,

  /// Pagine con campi di modulo.
  withForms,

  /// Pagine con link.
  withLinks,

  /// Pagine con timbri (e firme come timbro).
  withStamps,

  /// Pagine vuote: niente contenuto e nessuna annotazione.
  blank,

  /// Pagine con qualcosa sopra.
  notBlank,

  /// Pagine in piedi (piu' alte che larghe).
  portrait,

  /// Pagine in orizzontale (piu' larghe che alte).
  landscape,

  /// Pagine a cui punta un segnalibro.
  bookmarked,

  /// Pagine scelte nelle miniature.
  selected,

  /// Pagine dove la ricerca ha trovato la parola o la frase.
  searchHits,
}

/// Un filtro delle pagine: il [kind] sceglie un gruppo di pagine, e
/// [showMatching] dice se quel gruppo e' quello da mostrare (vero) o quello da
/// nascondere (falso).
class PdfPageFilter {
  const PdfPageFilter({
    this.kind = PdfPageFilterKind.all,
    this.showMatching = true,
    this.rangeText = '',
  });

  final PdfPageFilterKind kind;
  final bool showMatching;

  /// Solo per [PdfPageFilterKind.range]: l'elenco scritto dall'utente.
  final String rangeText;

  PdfPageFilter copyWith({
    PdfPageFilterKind? kind,
    bool? showMatching,
    String? rangeText,
  }) =>
      PdfPageFilter(
        kind: kind ?? this.kind,
        showMatching: showMatching ?? this.showMatching,
        rangeText: rangeText ?? this.rangeText,
      );
}

/// Legge un elenco di pagine scritto a mano (da 1): numeri e intervalli
/// separati da virgola, punto e virgola o spazio. `3-` va da 3 all'ultima,
/// `-5` dalla prima alla 5. Restituisce gli indici da 0, o null se il testo
/// non e' valido o nomina pagine che non ci sono.
Set<int>? parsePdfPageList(String text, int pageCount) {
  final out = <int>{};
  final parts = text.split(RegExp(r'[,;\s]+')).where((p) => p.isNotEmpty);
  for (final part in parts) {
    final match = RegExp(r'^(\d*)(-?)(\d*)$').firstMatch(part);
    if (match == null) return null;
    final a = match.group(1)!, dash = match.group(2)!, b = match.group(3)!;
    if (a.isEmpty && b.isEmpty) return null;
    if (dash.isEmpty) {
      if (b.isNotEmpty) return null;
      final n = int.parse(a);
      if (n < 1 || n > pageCount) return null;
      out.add(n - 1);
      continue;
    }
    final from = a.isEmpty ? 1 : int.parse(a);
    final to = b.isEmpty ? pageCount : int.parse(b);
    if (from < 1 || to > pageCount || from > to) return null;
    for (var n = from; n <= to; n++) {
      out.add(n - 1);
    }
  }
  return out.isEmpty ? null : out;
}

const _structuralSubtypes = {'Link', 'Popup'};
const _markupSubtypes = {'Highlight', 'Underline', 'StrikeOut', 'Squiggly'};

List<PdfAnnotation> _own(PdfPage page) => [
      for (final a in page.annotations)
        if (!_structuralSubtypes.contains(a.subtype)) a,
    ];

bool _hasNote(PdfPage page) {
  for (final a in _own(page)) {
    if (a.subtype == 'Text' || a.subtype == 'FreeText') return true;
    if (a.subtype != 'Widget' && (a.contents ?? '').trim().isNotEmpty) {
      return true;
    }
  }
  return false;
}

/// Le pagine che [kind] sceglie in [document] (indici da 0). [rangeText] serve
/// per [PdfPageFilterKind.range]; [selected] per [PdfPageFilterKind.selected].
/// Per un elenco non valido restituisce null.
Set<int>? pdfPagesMatching(
  PdfDocument document,
  PdfPageFilterKind kind, {
  String rangeText = '',
  Set<int> selected = const <int>{},
  Set<int> searchPages = const <int>{},
}) {
  final count = document.pageCount;
  Set<int> where(bool Function(int index, PdfPage page) test) => {
        for (var i = 0; i < count; i++)
          if (test(i, document.page(i))) i,
      };
  switch (kind) {
    case PdfPageFilterKind.all:
      return {for (var i = 0; i < count; i++) i};
    case PdfPageFilterKind.range:
      return parsePdfPageList(rangeText, count);
    case PdfPageFilterKind.even:
      return where((i, _) => i.isOdd);
    case PdfPageFilterKind.odd:
      return where((i, _) => i.isEven);
    case PdfPageFilterKind.withAnnotations:
      return where((_, p) => _own(p).isNotEmpty);
    case PdfPageFilterKind.withoutAnnotations:
      return where((_, p) => _own(p).isEmpty);
    case PdfPageFilterKind.withNotes:
      return where((_, p) => _hasNote(p));
    case PdfPageFilterKind.withoutNotes:
      return where((_, p) => !_hasNote(p));
    case PdfPageFilterKind.withMarkup:
      return where(
          (_, p) => p.annotations.any((a) => _markupSubtypes.contains(a.subtype)));
    case PdfPageFilterKind.withInk:
      return where((_, p) => p.annotations.any((a) => a.subtype == 'Ink'));
    case PdfPageFilterKind.withForms:
      return where((_, p) => p.annotations.any((a) => a.subtype == 'Widget'));
    case PdfPageFilterKind.withLinks:
      return where((_, p) => p.annotations.any((a) => a.subtype == 'Link'));
    case PdfPageFilterKind.withStamps:
      return where((_, p) => p.annotations.any((a) => a.subtype == 'Stamp'));
    case PdfPageFilterKind.blank:
      return where((_, p) => p.rawContentLength == 0 && _own(p).isEmpty);
    case PdfPageFilterKind.notBlank:
      return where((_, p) => p.rawContentLength != 0 || _own(p).isNotEmpty);
    case PdfPageFilterKind.portrait:
      return where((_, p) {
        final size = pdfRegionDisplaySize(p.cropBox, p.rotation);
        return size.height >= size.width;
      });
    case PdfPageFilterKind.landscape:
      return where((_, p) {
        final size = pdfRegionDisplaySize(p.cropBox, p.rotation);
        return size.width > size.height;
      });
    case PdfPageFilterKind.bookmarked:
      final pages = <int>{};
      void visit(List<PdfOutlineItem> items) {
        for (final item in items) {
          final page = item.destination?.pageIndex;
          if (page != null && page >= 0 && page < count) pages.add(page);
          visit(item.children);
        }
      }

      visit(PdfOutline.of(document).items);
      return pages;
    case PdfPageFilterKind.selected:
      return {
        for (final i in selected)
          if (i >= 0 && i < count) i,
      };
    case PdfPageFilterKind.searchHits:
      return {
        for (final i in searchPages)
          if (i >= 0 && i < count) i,
      };
  }
}

/// Le pagine da nascondere per [filter]: quelle fuori dal gruppo scelto se si
/// mostra solo il gruppo, quelle del gruppo se lo si nasconde. Insieme vuoto =
/// nessun filtro. Null se l'elenco scritto non e' valido.
Set<int>? pdfHiddenPagesFor(
  PdfDocument document,
  PdfPageFilter filter, {
  Set<int> selected = const <int>{},
  Set<int> searchPages = const <int>{},
}) {
  if (filter.kind == PdfPageFilterKind.all) return const <int>{};
  final matching = pdfPagesMatching(document, filter.kind,
      rangeText: filter.rangeText,
      selected: selected,
      searchPages: searchPages);
  if (matching == null) return null;
  final count = document.pageCount;
  return filter.showMatching
      ? {
          for (var i = 0; i < count; i++)
            if (!matching.contains(i)) i,
        }
      : matching;
}
