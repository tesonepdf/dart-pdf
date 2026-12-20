import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart';

// Indice nel PDF unito: quando si uniscono due o più documenti, davanti a
// tutto si mette una pagina (o più) con il nome di ogni documento e la pagina
// da cui parte, e ogni documento diventa anche un segnalibro. Il testo lo
// scrive il motore (Helvetica).

/// Il nome di un file senza l'estensione `.pdf`.
String indexTitle(String fileName) {
  final name = fileName.trim();
  return name.toLowerCase().endsWith('.pdf')
      ? name.substring(0, name.length - 4)
      : name;
}

const _perIndexPage = 40;

/// Aggiunge l'indice davanti al PDF [merged], fatto dall'unione dei
/// documenti [titles] (nell'ordine) di [pageCounts] pagine ciascuno. Torna
/// [merged] com'è se i documenti sono meno di due o se i conti non tornano.
Uint8List addMergeIndex(
  Uint8List merged,
  List<String> titles,
  List<int> pageCounts,
) {
  if (titles.length < 2 || titles.length != pageCounts.length) return merged;
  final doc = PdfDocument.open(merged);
  if (pageCounts.fold<int>(0, (a, b) => a + b) != doc.pageCount) return merged;
  final editor = PdfEditor(doc);
  final indexPages = (titles.length + _perIndexPage - 1) ~/ _perIndexPage;
  final first = doc.pageCount > 0 ? doc.page(0).cropBox : null;
  final width = first?.width ?? 595.28;
  final height = first?.height ?? 841.89;
  for (var k = 0; k < indexPages; k++) {
    editor.insertBlankPage(width: width, height: height, at: k);
  }
  var start = indexPages;
  final starts = <int>[];
  for (final count in pageCounts) {
    starts.add(start);
    start += count;
  }
  for (var k = 0; k < indexPages; k++) {
    editor.stampPage(k, (stamp) {
      var y = height - 60;
      if (k == 0) {
        stamp.text('Indice', x: 48, y: y, size: 20, bold: true);
        y -= 34;
      }
      final from = k * _perIndexPage;
      final to = (from + _perIndexPage).clamp(0, titles.length).toInt();
      for (var i = from; i < to; i++) {
        var title = indexTitle(titles[i]);
        if (title.length > 70) title = '${title.substring(0, 67)}...';
        stamp.text(title, x: 48, y: y, size: 11);
        stamp.text('${starts[i] + 1}', x: width - 90, y: y, size: 11);
        y -= 17;
      }
    });
  }
  for (var i = 0; i < titles.length; i++) {
    editor.addOutlineItem(indexTitle(titles[i]), pageIndex: starts[i]);
  }
  return editor.save();
}
