import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_graphics/pdf_graphics.dart' show PdfTextExtractor;

import 'package:dart_pdf_editor_app/office_to_pdf.dart';

const _w = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
const _r =
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

Uint8List _docx(String body,
    {String sect = '', Map<String, String> extra = const {}, List<int>? image}) {
  final a = Archive();
  void add(String name, String text) {
    final b = utf8.encode(text);
    a.addFile(ArchiveFile(name, b.length, b));
  }

  add('word/document.xml',
      '<?xml version="1.0"?><w:document $_w $_r><w:body>$body$sect</w:body></w:document>');
  extra.forEach(add);
  if (image != null) a.addFile(ArchiveFile('word/media/image1.png', image.length, image));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

String _text(Uint8List pdf) {
  final d = PdfDocument.open(pdf);
  final b = StringBuffer();
  for (var i = 0; i < d.pageCount; i++) {
    b.writeln(PdfTextExtractor.extract(d, i).text);
  }
  return b.toString();
}

String _p(String text, {String props = ''}) =>
    '<w:p><w:pPr>$props</w:pPr><w:r><w:t xml:space="preserve">$text</w:t></w:r></w:p>';

void main() {
  group('Word interno: .docx', () {
    test('testo con accenti, grassetto e casella: tutte le parole ci sono', () {
      final body = '${_p('Perché è già così, città e più')}'
          '<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Grassetto</w:t></w:r>'
          '<w:r><w:t xml:space="preserve"> e normale \u2610 casella</w:t></w:r></w:p>';
      final r = wordBytesToPdf(_docx(body));
      expect(String.fromCharCodes(r.pdf.sublist(0, 5)), '%PDF-');
      final t = _text(r.pdf);
      for (final w in ['Perché', 'già', 'città', 'Grassetto', 'normale', 'casella']) {
        expect(t, contains(w));
      }
      expect(r.report.reliable, isTrue, reason: '${r.report.summary}\n$t');
      expect(r.report.coverage, 1.0);
    });

    test('tabella con bordi: contenuto, righe e tracciati', () {
      const cell =
          '<w:tc><w:tcPr><w:tcW w:w="2000" w:type="dxa"/></w:tcPr>';
      final body = '<w:tbl><w:tblPr><w:tblBorders>'
          '<w:top w:val="single" w:sz="4"/><w:left w:val="single" w:sz="4"/>'
          '<w:bottom w:val="single" w:sz="4"/><w:right w:val="single" w:sz="4"/>'
          '<w:insideH w:val="single" w:sz="4"/><w:insideV w:val="single" w:sz="4"/>'
          '</w:tblBorders></w:tblPr>'
          '<w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/></w:tblGrid>'
          '<w:tr>${cell}${_p('Nome')}</w:tc>${cell}${_p('Cognome')}</w:tc></w:tr>'
          '<w:tr>${cell}${_p('Mario')}</w:tc>${cell}${_p('Rossi')}</w:tc></w:tr>'
          '</w:tbl>';
      final r = wordBytesToPdf(_docx(body));
      final t = _text(r.pdf);
      for (final w in ['Nome', 'Cognome', 'Mario', 'Rossi']) {
        expect(t, contains(w));
      }
      expect(r.report.tables, 1);
      expect(r.report.tablesPlaced, 1);
      expect(r.report.reliable, isTrue, reason: r.report.summary);
      // I bordi sono linee tracciate nel contenuto della pagina.
      final stream = latin1.decode(r.pdf, allowInvalid: true);
      expect(RegExp(r'(^|\s)S(\s|$)').allMatches(stream).length, greaterThan(6),
          reason: 'nessun tratto di bordo nel contenuto della pagina');
    });

    test('elenco numerato dal file di numerazione', () {
      const numbering = '<?xml version="1.0"?><w:numbering $_w>'
          '<w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0">'
          '<w:start w:val="1"/><w:numFmt w:val="decimal"/>'
          '<w:lvlText w:val="%1."/>'
          '<w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>'
          '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>';
      const np = '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr>';
      final body = '${_p('Primo punto', props: np)}${_p('Secondo punto', props: np)}';
      final r = wordBytesToPdf(_docx(body, extra: {'word/numbering.xml': numbering}));
      final t = _text(r.pdf);
      expect(t, contains('1.'));
      expect(t, contains('2.'));
      expect(t, contains('Secondo'));
      expect(r.report.reliable, isTrue, reason: r.report.summary);
    });

    test('interruzione di pagina: due pagine', () {
      final body = '${_p('Pagina uno')}'
          '<w:p><w:r><w:br w:type="page"/></w:r></w:p>${_p('Pagina due')}';
      final r = wordBytesToPdf(_docx(body));
      expect(PdfDocument.open(r.pdf).pageCount, 2);
      expect(_text(r.pdf), contains('due'));
    });

    test('formato e margini della pagina dal file', () {
      const sect = '<w:sectPr><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/>'
          '<w:pgMar w:top="1000" w:right="1000" w:bottom="1000" w:left="1000"/></w:sectPr>';
      final r = wordBytesToPdf(_docx(_p('Orizzontale'), sect: sect));
      final page = PdfDocument.open(r.pdf).page(0);
      expect(page.cropBox.width, closeTo(841.9, 0.5));
      expect(page.cropBox.height, closeTo(595.3, 0.5));
    });

    test('piede di pagina con il numero di pagina', () {
      const rels = '<?xml version="1.0"?><Relationships '
          'xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId9" Target="footer1.xml"/></Relationships>';
      const footer = '<?xml version="1.0"?><w:ftr $_w>'
          '<w:p><w:r><w:t xml:space="preserve">Pagina </w:t></w:r>'
          '<w:fldSimple w:instr=" PAGE "><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>';
      const sect = '<w:sectPr><w:footerReference w:type="default" r:id="rId9"/></w:sectPr>';
      final body = '${_p('Uno')}<w:p><w:r><w:br w:type="page"/></w:r></w:p>${_p('Due')}';
      final r = wordBytesToPdf(_docx(body, sect: sect, extra: {
        'word/_rels/document.xml.rels': rels,
        'word/footer1.xml': footer,
      }));
      final d = PdfDocument.open(r.pdf);
      expect(PdfTextExtractor.extract(d, 0).text, contains('Pagina 1'));
      expect(PdfTextExtractor.extract(d, 1).text, contains('Pagina 2'));
    });

    test('immagine incorporata', () {
      final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
      const rels = '<?xml version="1.0"?><Relationships '
          'xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId5" Target="media/image1.png"/></Relationships>';
      const drawing = '<w:p><w:r><w:drawing><wp:inline '
          'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
          'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
          '<wp:extent cx="1270000" cy="635000"/><a:graphic><a:graphicData>'
          '<a:blip r:embed="rId5"/></a:graphicData></a:graphic></wp:inline>'
          '</w:drawing></w:r></w:p>';
      final r = wordBytesToPdf(
          _docx('$drawing${_p('Sotto')}', extra: {'word/_rels/document.xml.rels': rels}, image: png));
      expect(r.report.images, 1);
      expect(r.report.imagesPlaced, 1);
      expect(latin1.decode(r.pdf, allowInvalid: true), contains('/Subtype /Image'));
    });

    test('file non Word: errore chiaro', () {
      expect(() => wordBytesToPdf(Uint8List.fromList(utf8.encode('ciao a tutti'))),
          throwsFormatException);
    });
  });

  group('Word interno: RTF', () {
    test('testo e formattazione di base', () {
      const rtf = r'{\rtf1\ansi{\fonttbl{\f0\fswiss Arial;}}\f0\fs24 Ciao \b mondo\b0  intero\par Seconda riga\par}';
      final r = wordBytesToPdf(Uint8List.fromList(latin1.encode(rtf)));
      final t = _text(r.pdf);
      expect(t, contains('Ciao'));
      expect(t, contains('mondo'));
      expect(t, contains('Seconda'));
      expect(r.report.reliable, isTrue, reason: r.report.summary);
    });
  });
}
