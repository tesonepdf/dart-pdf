import 'dart:math' as math;

import 'package:dart_pdf_editor/dart_pdf_editor.dart'
    show PdfDialogSubmit, showPdfDialog;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_document/pdf_document.dart';

import 'incoming_file.dart';
import 'merge_index.dart';
import 'l10n/app_l10n.dart';

/// What to do with several PDFs the OS opened at once.
enum IncomingFilesAction { separate, combine }

/// Asks whether several PDFs the OS opened together should open in their own
/// tabs or be combined into one new document, and in which order. The list
/// starts in file-name order (the order the OS delivers them in is not the
/// order the user selected them in on every platform) and can be reordered
/// by dragging. Returns null when cancelled.
///
/// [combineOnly] is for files the user already chose to combine (the OS's
/// "Combine with DartPDF" entry): the dialog then only sets the order.
Future<({IncomingFilesAction action, List<IncomingFile> files, int perSheet})?>
    showIncomingFilesDialog(BuildContext context, List<IncomingFile> files,
        {bool combineOnly = false}) {
  final order = [...files]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  // Documenti per pagina: 1 = una dopo l'altra (pagine diverse), 2-4 = a
  // gruppi di quel numero sulla stessa pagina, 0 = tutti sulla stessa pagina.
  var perSheet = 1;
  return showPdfDialog(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final l10n = appL10n(context);
        void close(IncomingFilesAction action) =>
            Navigator.of(context)
                .pop((action: action, files: order, perSheet: perSheet));
        final italian = Localizations.localeOf(context).languageCode == 'it';
        final options = <int>[
          1,
          for (var k = 2; k <= 4; k++)
            if (k < order.length) k,
          0,
        ];
        String optionLabel(int k) => switch (k) {
              1 => italian
                  ? "Una dopo l'altra (pagine diverse)"
                  : 'One after another (separate pages)',
              0 => italian
                  ? 'Tutti sulla stessa pagina'
                  : 'All on the same page',
              _ => italian
                  ? '$k documenti per pagina'
                  : '$k documents per page',
            };
        return AlertDialog(
          key: const ValueKey('incoming-files-dialog'),
          title: Text(combineOnly
              ? l10n.incomingFilesCombineTitle(order.length)
              : l10n.incomingFilesTitle(order.length)),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(combineOnly
                    ? l10n.incomingFilesCombineMessage
                    : l10n.incomingFilesMessage),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ReorderableListView.builder(
                    key: const ValueKey('incoming-files-order'),
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    itemCount: order.length,
                    onReorderItem: (from, to) =>
                        setState(() => order.insert(to, order.removeAt(from))),
                    itemBuilder: (context, index) => ListTile(
                      key: ObjectKey(order[index]),
                      dense: true,
                      leading: const Icon(Icons.picture_as_pdf_outlined),
                      title: Text(
                        order[index].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: ReorderableDragStartListener(
                        index: index,
                        child: const Icon(Icons.drag_handle),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(italian ? 'Come unirli' : 'How to combine'),
                DropdownButton<int>(
                  key: const ValueKey('incoming-files-per-sheet'),
                  isExpanded: true,
                  value: perSheet,
                  items: [
                    for (final k in options)
                      DropdownMenuItem<int>(
                          value: k, child: Text(optionLabel(k))),
                  ],
                  onChanged: (value) =>
                      setState(() => perSheet = value ?? 1),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.cancel),
            ),
            if (!combineOnly)
              TextButton(
                key: const ValueKey('incoming-files-separate'),
                onPressed: () => close(IncomingFilesAction.separate),
                child: Text(l10n.editorOpenInNewTab(order.length)),
              ),
            PdfDialogSubmit.action(
              onSubmit: () => close(IncomingFilesAction.combine),
              child: FilledButton(
                key: const ValueKey('incoming-files-combine'),
                onPressed: () => close(IncomingFilesAction.combine),
                child: Text(l10n.incomingFilesCombine),
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Concatenates [pdfs] into one new PDF, off the UI isolate where there is
/// one. See [PdfMerger.merge] for what carries over.
///
/// Con [perSheet] diverso da 1 i documenti non vanno in pagine diverse ma
/// affiancati sullo stesso foglio: a gruppi di [perSheet] documenti (2-4), o
/// tutti insieme con 0. Su ogni foglio va la pagina n di ciascun documento del
/// gruppo (la prima pagina di ognuno sul primo foglio, la seconda sul
/// secondo, e così via).
///
/// Con [titles] (un nome per documento, nello stesso ordine) e documenti in
/// pagine diverse, davanti si mette l'indice e ogni documento diventa un
/// segnalibro (vedi [addMergeIndex]).
Future<Uint8List> combinePdfs(List<Uint8List> pdfs,
        {int perSheet = 1, List<String>? titles}) =>
    perSheet == 1 || pdfs.length < 2
        ? (titles != null && pdfs.length >= 2 && titles.length == pdfs.length
            ? compute(_mergeWithIndex, (pdfs: pdfs, titles: titles),
                debugLabel: 'combine PDFs with index')
            : compute(_merge, pdfs, debugLabel: 'combine PDFs'))
        : compute(_mergeOnSheets, (pdfs: pdfs, perSheet: perSheet),
            debugLabel: 'combine PDFs on sheets');

Uint8List _merge(List<Uint8List> pdfs) => PdfMerger.merge(pdfs);

Uint8List _mergeWithIndex(({List<Uint8List> pdfs, List<String> titles}) args) {
  final merged = PdfMerger.merge(args.pdfs);
  try {
    return addMergeIndex(merged, args.titles, [
      for (final bytes in args.pdfs) PdfDocument.open(bytes).pageCount,
    ]);
  } on Object {
    // l'indice e' un di piu': se non si riesce il PDF unito resta com'e'
    return merged;
  }
}

Uint8List _mergeOnSheets(({List<Uint8List> pdfs, int perSheet}) args) {
  final docs = [for (final bytes in args.pdfs) PdfDocument.open(bytes)];
  final group = args.perSheet <= 0 ? docs.length : args.perSheet;
  final (cols, rows) = switch (group) {
    2 => (2, 1),
    3 => (3, 1),
    _ => () {
        final c = math.sqrt(group).ceil();
        return (c, (group / c).ceil());
      }(),
  };
  // 2 e 3 documenti affiancati stanno meglio su un foglio per largo.
  final landscape = group == 2 || group == 3;
  final sheetW = landscape ? 841.89 : 595.28;
  final sheetH = landscape ? 595.28 : 841.89;
  const margin = 20.0;
  const gap = 10.0;
  final cellW = (sheetW - 2 * margin - gap * (cols - 1)) / cols;
  final cellH = (sheetH - 2 * margin - gap * (rows - 1)) / rows;

  // Un foglio = (documento, pagina) per ogni posto del gruppo.
  final sheets = <List<({PdfDocument doc, int page})>>[];
  for (var start = 0; start < docs.length; start += group) {
    final members = docs.sublist(start, math.min(start + group, docs.length));
    final pageCount = members.map((d) => d.pageCount).reduce(math.max);
    for (var p = 0; p < pageCount; p++) {
      sheets.add([
        for (final d in members)
          if (p < d.pageCount) (doc: d, page: p),
      ]);
    }
  }

  final editor = PdfEditor(PdfDocument.open(PdfBlankDocument.create(
      pageSize: PdfPageSize(sheetW, sheetH), pageCount: sheets.length)));
  final imports = PdfSheetImports();
  for (var s = 0; s < sheets.length; s++) {
    // Il posto dipende dal documento, non dalle pagine che ha: un documento
    // più corto lascia vuoto il suo posto sui fogli dopo.
    final members = sheets[s];
    for (final item in members) {
      final slot = docs.indexOf(item.doc) % group;
      final col = slot % cols;
      final row = slot ~/ cols;
      final page = item.doc.page(item.page);
      final region = page.cropBox;
      final size = pdfRegionDisplaySize(region, page.rotation);
      if (size.width <= 0 || size.height <= 0) continue;
      final scale = math.min(cellW / size.width, cellH / size.height);
      final cellX = margin + col * (cellW + gap);
      final cellTop = sheetH - margin - row * (cellH + gap);
      editor.placePageRegion(
        imports,
        sheet: s,
        source: item.doc,
        sourcePage: item.page,
        region: region,
        x: cellX + (cellW - size.width * scale) / 2,
        y: cellTop - cellH + (cellH - size.height * scale) / 2,
        scale: scale,
      );
    }
  }
  return Uint8List.fromList(editor.save());
}
