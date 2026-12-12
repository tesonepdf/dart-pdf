import 'package:material_ui/material_ui.dart';

import 'design/editor_presenter.dart';
import 'editing/editing_controller.dart';
import 'page_filter.dart';

/// Il nome di [kind] nel dialogo.
String pdfPageFilterKindLabel(PdfPageFilterKind kind, {required bool it}) =>
    switch (kind) {
      PdfPageFilterKind.all =>
        it ? 'Tutte le pagine (nessun filtro)' : 'All pages (no filter)',
      PdfPageFilterKind.range =>
        it ? 'Pagine che scelgo io' : 'Pages I choose',
      PdfPageFilterKind.even => it ? 'Pagine pari' : 'Even pages',
      PdfPageFilterKind.odd => it ? 'Pagine dispari' : 'Odd pages',
      PdfPageFilterKind.withAnnotations =>
        it ? 'Con annotazioni' : 'With annotations',
      PdfPageFilterKind.withoutAnnotations =>
        it ? 'Senza annotazioni' : 'Without annotations',
      PdfPageFilterKind.withNotes => it ? 'Con note' : 'With notes',
      PdfPageFilterKind.withoutNotes => it ? 'Senza note' : 'Without notes',
      PdfPageFilterKind.withMarkup =>
        it ? 'Con testo evidenziato o sottolineato' : 'With marked-up text',
      PdfPageFilterKind.withInk =>
        it ? 'Con disegni a mano' : 'With freehand drawings',
      PdfPageFilterKind.withForms => it ? 'Con campi di modulo' : 'With form fields',
      PdfPageFilterKind.withLinks => it ? 'Con link' : 'With links',
      PdfPageFilterKind.withStamps => it ? 'Con timbri' : 'With stamps',
      PdfPageFilterKind.blank => it ? 'Pagine vuote' : 'Blank pages',
      PdfPageFilterKind.notBlank => it ? 'Pagine non vuote' : 'Non-blank pages',
      PdfPageFilterKind.portrait => it ? 'Pagine in piedi' : 'Portrait pages',
      PdfPageFilterKind.landscape =>
        it ? 'Pagine orizzontali' : 'Landscape pages',
      PdfPageFilterKind.bookmarked =>
        it ? 'Con un segnalibro' : 'With a bookmark',
      PdfPageFilterKind.selected =>
        it ? 'Pagine scelte nelle miniature' : 'Pages selected in thumbnails',
      PdfPageFilterKind.searchHits =>
        it ? 'Pagine trovate dalla ricerca' : 'Pages found by the search',
    };

/// Fa scegliere quali pagine mostrare nel visore e nelle miniature. Il filtro
/// e' solo a schermo: il PDF non cambia, e stampa e condivisione restano
/// com'erano. Si toglie scegliendo "Tutte le pagine" o con "Togli filtro".
///
/// [searchPages] sono le pagine dove la ricerca attuale ha trovato qualcosa
/// (vuoto se non c'e' una ricerca) e [searchQuery] il testo cercato: servono
/// al criterio "Pagine trovate dalla ricerca", che vale per i risultati di
/// quando si preme Applica.
Future<void> showPdfPageFilterDialog(
  BuildContext context,
  PdfEditingController controller, {
  Set<int> searchPages = const <int>{},
  String searchQuery = '',
  PdfPageFilterKind? initialKind,
}) =>
    pdfPresentDialog<void>(
      context,
      builder: (context) => _PdfPageFilterDialog(
        controller: controller,
        searchPages: searchPages,
        searchQuery: searchQuery,
        initialKind: initialKind,
      ),
    );

class _PdfPageFilterDialog extends StatefulWidget {
  const _PdfPageFilterDialog({
    required this.controller,
    required this.searchPages,
    required this.searchQuery,
    this.initialKind,
  });

  final PdfEditingController controller;
  final Set<int> searchPages;
  final String searchQuery;
  final PdfPageFilterKind? initialKind;

  @override
  State<_PdfPageFilterDialog> createState() => _PdfPageFilterDialogState();
}

class _PdfPageFilterDialogState extends State<_PdfPageFilterDialog> {
  late PdfPageFilter _filter = widget.initialKind == null
      ? widget.controller.lastPageFilter
      : widget.controller.lastPageFilter.copyWith(kind: widget.initialKind);
  late final TextEditingController _range =
      TextEditingController(text: _filter.rangeText);

  @override
  void dispose() {
    _range.dispose();
    super.dispose();
  }

  Set<int> get _selected => widget.controller.selectedPages.toSet();

  /// Le pagine da nascondere ora, o null se l'elenco scritto non e' valido.
  Set<int>? get _hidden => pdfHiddenPagesFor(
        widget.controller.document,
        _filter,
        selected: _selected,
        searchPages: widget.searchPages,
      );

  void _apply() {
    final hidden = _hidden;
    if (hidden == null) return;
    final controller = widget.controller;
    controller.lastPageFilter = _filter;
    controller.setHiddenPages(hidden,
        pageCount: controller.document.pageCount);
    Navigator.of(context).pop();
  }

  void _clear() {
    widget.controller.clearPageFilter();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final it = Localizations.localeOf(context).languageCode == 'it';
    final total = widget.controller.document.pageCount;
    final hidden = _hidden;
    final needsList = _filter.kind == PdfPageFilterKind.range;
    final everythingHidden = hidden != null && hidden.length >= total;
    String summary;
    if (hidden == null) {
      summary = it
          ? 'Scrivi le pagine, per esempio 1-3, 7, 10-'
          : 'Write the pages, for example 1-3, 7, 10-';
    } else if (_filter.kind == PdfPageFilterKind.all) {
      summary = it ? 'Si vedono tutte le $total pagine.' : 'All $total pages show.';
    } else if (everythingHidden) {
      summary = it
          ? 'Cosi non resterebbe nessuna pagina: il filtro non si applica.'
          : 'No page would be left: the filter would not apply.';
    } else {
      final shown = total - hidden.length;
      summary = it
          ? 'Si vedono $shown pagine su $total.'
          : '$shown of $total pages show.';
    }
    return AlertDialog(
      key: const ValueKey('pdf-page-filter-dialog'),
      title: Text(it ? 'Filtra pagine' : 'Filter pages'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                it
                    ? 'Il filtro vale per il visore e per le miniature. Il '
                        'file non cambia.'
                    : 'The filter applies to the viewer and the thumbnails. '
                        'The file does not change.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              DropdownButton<PdfPageFilterKind>(
                key: const ValueKey('pdf-page-filter-kind'),
                isExpanded: true,
                value: _filter.kind,
                items: [
                  for (final kind in PdfPageFilterKind.values)
                    DropdownMenuItem(
                      value: kind,
                      child: Text(pdfPageFilterKindLabel(kind, it: it)),
                    ),
                ],
                onChanged: (kind) {
                  if (kind != null) {
                    setState(() => _filter = _filter.copyWith(kind: kind));
                  }
                },
              ),
              if (_filter.kind != PdfPageFilterKind.all) ...[
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  key: const ValueKey('pdf-page-filter-mode'),
                  segments: [
                    ButtonSegment(
                        value: true,
                        label: Text(it ? 'Mostra solo' : 'Show only')),
                    ButtonSegment(
                        value: false, label: Text(it ? 'Nascondi' : 'Hide')),
                  ],
                  selected: {_filter.showMatching},
                  onSelectionChanged: (value) => setState(
                      () => _filter = _filter.copyWith(showMatching: value.first)),
                ),
              ],
              if (needsList) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('pdf-page-filter-range'),
                  controller: _range,
                  decoration: InputDecoration(
                    labelText: it ? 'Pagine' : 'Pages',
                    hintText: '1-3, 7, 10-',
                    errorText: hidden == null && _range.text.trim().isNotEmpty
                        ? (it ? 'Elenco non valido' : 'Invalid list')
                        : null,
                  ),
                  onChanged: (text) => setState(
                      () => _filter = _filter.copyWith(rangeText: text)),
                ),
              ],
              if (_filter.kind == PdfPageFilterKind.selected &&
                  _selected.isEmpty) ...[
                const SizedBox(height: 8),
                Text(it
                    ? 'Nelle miniature non c\'e\' nessuna pagina scelta.'
                    : 'No page is selected in the thumbnails.'),
              ],
              if (_filter.kind == PdfPageFilterKind.searchHits) ...[
                const SizedBox(height: 8),
                Text(widget.searchPages.isEmpty
                    ? (it
                        ? 'Non c\'e\' una ricerca con risultati: cerca prima '
                            'una parola o una frase.'
                        : 'There is no search with results: search for a '
                            'word or phrase first.')
                    : (it
                        ? 'Ricerca "${widget.searchQuery}": trovata in '
                            '${widget.searchPages.length} pagine.'
                        : 'Search "${widget.searchQuery}": found on '
                            '${widget.searchPages.length} pages.')),
              ],
              const SizedBox(height: 12),
              Text(summary, key: const ValueKey('pdf-page-filter-summary')),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('pdf-page-filter-clear'),
          onPressed: widget.controller.hiddenPages.value.isEmpty
              ? null
              : _clear,
          child: Text(it ? 'Togli filtro' : 'Remove filter'),
        ),
        TextButton(
          key: const ValueKey('pdf-page-filter-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(it ? 'Annulla' : 'Cancel'),
        ),
        FilledButton(
          key: const ValueKey('pdf-page-filter-apply'),
          onPressed: hidden == null || everythingHidden ? null : _apply,
          child: Text(it ? 'Applica' : 'Apply'),
        ),
      ],
    );
  }
}
