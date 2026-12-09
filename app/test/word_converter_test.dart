import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_graphics/pdf_graphics.dart' show PdfTextExtractor;

import 'package:dart_pdf_editor_app/excel/excel_pdf.dart';
import 'package:dart_pdf_editor_app/excel/excel_read.dart';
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

  group('Excel interno', () {
    test('.xlsx: valori, data e celle unite, una pagina per foglio', () {
      final a = Archive();
      void add(String name, String text) {
        final b = utf8.encode(text);
        a.addFile(ArchiveFile(name, b.length, b));
      }

      add('xl/workbook.xml',
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" $_r>'
          '<sheets><sheet name="Dati" sheetId="1" r:id="rId1"/></sheets></workbook>');
      add('xl/_rels/workbook.xml.rels',
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>');
      add('xl/sharedStrings.xml',
          '<sst><si><t>Nome</t></si><si><t>Mario</t></si></sst>');
      add('xl/styles.xml',
          '<styleSheet><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>');
      add('xl/worksheets/sheet1.xml',
          '<worksheet><sheetData>'
          '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
          '<row r="2"><c r="A2"><v>12.5</v></c><c r="B2" s="1"><v>45000</v></c>'
          '<c r="C2" t="str"><f>A2*2</f><v>25</v></c></row>'
          '</sheetData><mergeCells count="1"><mergeCell ref="C1:D1"/></mergeCells></worksheet>');
      final bytes = Uint8List.fromList(ZipEncoder().encode(a));
      final r = excelBytesToPdf(bytes);
      final d = PdfDocument.open(r.pdf);
      expect(d.pageCount, 1);
      final t = _text(r.pdf);
      for (final w in ['Nome', 'Mario', '12,5', '15/03/2023', '25']) {
        expect(t, contains(w));
      }
      expect(r.report.reliable, isTrue, reason: '${r.report.summary}\n$t');
    });

    test('.csv con punto e virgola', () {
      final r = excelBytesToPdf(Uint8List.fromList(utf8.encode('Voce;Importo\nPane;2,5\n')));
      final t = _text(r.pdf);
      expect(t, contains('Voce'));
      expect(t, contains('2,5'));
      expect(r.report.reliable, isTrue, reason: r.report.summary);
    });

    test('.xls (BIFF8): testo, numeri, RK e data', () {
      Uint8List rec(int id, List<int> data) => Uint8List.fromList(
          [id & 255, id >> 8, data.length & 255, data.length >> 8, ...data]);
      List<int> u16(int v) => [v & 255, v >> 8];
      List<int> u32(int v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255];
      List<int> text(String s) => [...u16(s.length), 0, ...s.codeUnits];

      final globals = <int>[];
      globals.addAll(rec(0x0809, [...u16(0x0600), ...u16(0x0005), ...List.filled(12, 0)]));
      final boundsheetAt = globals.length;
      globals.addAll(rec(0x0085, [...u32(0), 0, 0, 4, 0, ...'Dati'.codeUnits]));
      globals.addAll(rec(0x00E0, [...u16(0), ...u16(0), ...List.filled(16, 0)]));
      globals.addAll(rec(0x00E0, [...u16(0), ...u16(14), ...List.filled(16, 0)]));
      globals.addAll(rec(0x00FC, [...u32(2), ...u32(2), ...text('Nome'), ...text('Mario')]));
      globals.addAll(rec(0x000A, const []));

      final sheet = <int>[];
      sheet.addAll(rec(0x0809, [...u16(0x0600), ...u16(0x0010), ...List.filled(12, 0)]));
      sheet.addAll(rec(0x00FD, [...u16(0), ...u16(0), ...u16(0), ...u32(0)]));
      sheet.addAll(rec(0x00FD, [...u16(0), ...u16(1), ...u16(0), ...u32(1)]));
      final nb = ByteData(8)..setFloat64(0, 12.5, Endian.little);
      sheet.addAll(rec(0x0203, [...u16(1), ...u16(0), ...u16(0), ...nb.buffer.asUint8List()]));
      sheet.addAll(rec(0x027E, [...u16(1), ...u16(1), ...u16(1), ...u32((45000 << 2) | 2)]));
      sheet.addAll(rec(0x000A, const []));

      // La posizione del foglio nel flusso va scritta nel BOUNDSHEET.
      final sheetAt = globals.length;
      final at = boundsheetAt + 4;
      globals.setRange(at, at + 4, u32(sheetAt));
      final stream = Uint8List.fromList([...globals, ...sheet]);

      final sheets = readXlsWorkbookStream(stream);
      expect(sheets.length, 1);
      final pdf = sheetsToPdf(sheets, WordReport());
      final t = _text(pdf);
      for (final w in ['Nome', 'Mario', '12,5', '15/03/2023']) {
        expect(t, contains(w));
      }
    });
  });
}
