import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../word/cfb.dart';
import '../word/word_xml.dart';

/// Lettura di fogli di calcolo: `.xlsx`, `.xls` (BIFF8) e `.csv`. Contano i
/// valori delle celle come si vedono (il risultato delle formule, non la
/// formula) e, solo per renderli leggibili, le date; stili e formati dei
/// numeri non si leggono.

class XCell {
  const XCell(this.text, {this.numeric = false});

  final String text;

  /// Numeri e date: si allineano a destra.
  final bool numeric;
}

class XSheet {
  XSheet(this.name);

  final String name;
  final Map<int, Map<int, XCell>> rows = {};
  final List<(int, int, int, int)> merges = []; // riga1, colonna1, riga2, colonna2
  int maxRow = -1;
  int maxCol = -1;

  void set(int r, int c, XCell cell) {
    if (cell.text.isEmpty) return;
    (rows[r] ??= {})[c] = cell;
    if (r > maxRow) maxRow = r;
    if (c > maxCol) maxCol = c;
  }

  bool get isEmpty => maxRow < 0;
}

/// Un numero come lo mostra Excel senza formato: interi senza decimali, gli
/// altri con la virgola e senza zeri inutili.
String formatNumber(double v) {
  if (v.isNaN || v.isInfinite) return '';
  if (v == v.roundToDouble() && v.abs() < 1e15) return v.toInt().toString();
  var s = v.toStringAsPrecision(10);
  if (s.contains('e')) return s.replaceAll('.', ',');
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s.replaceAll('.', ',');
}

String _two(int n) => n < 10 ? '0$n' : '$n';

/// Numero seriale di Excel come data (e ora, se c'e').
String formatExcelDate(double v) {
  final days = v.floor();
  final frac = v - days;
  final secs = (frac * 86400).round();
  final base = DateTime.utc(1899, 12, 30).add(Duration(days: days, seconds: secs));
  final time = '${_two(base.hour)}:${_two(base.minute)}';
  if (days <= 0) return '$time${base.second != 0 ? ':${_two(base.second)}' : ''}';
  final date = '${_two(base.day)}/${_two(base.month)}/${base.year}';
  return secs == 0 || (base.hour == 0 && base.minute == 0 && base.second == 0)
      ? date
      : '$date $time';
}

/// Il formato numerico indica una data o un'ora.
bool isDateFormat(int id, String? code) {
  if ((id >= 14 && id <= 22) ||
      (id >= 27 && id <= 36) ||
      (id >= 45 && id <= 47) ||
      (id >= 50 && id <= 58)) {
    return true;
  }
  if (code == null) return false;
  final c = code
      .replaceAll(RegExp(r'"[^"]*"'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .replaceAll(RegExp(r'\\.'), '')
      .toLowerCase();
  if (c.contains('general')) return false;
  return RegExp('[dmyhs]').hasMatch(c);
}

int _colIndex(String letters) {
  var n = 0;
  for (final u in letters.toUpperCase().codeUnits) {
    if (u < 65 || u > 90) break;
    n = n * 26 + (u - 64);
  }
  return n - 1;
}

(int, int)? _cellRef(String ref) {
  final m = RegExp(r'^([A-Za-z]+)(\d+)$').firstMatch(ref);
  if (m == null) return null;
  return (int.parse(m[2]!) - 1, _colIndex(m[1]!));
}

// ---------------------------------------------------------------------- xlsx

String? _read(Archive a, String path) {
  final f = a.findFile(path);
  if (f == null) return null;
  return utf8.decode(f.content as List<int>, allowMalformed: true);
}

String _textOf(WXml si) {
  final b = StringBuffer();
  void walk(WXml e) {
    if (e.local == 'rPh') return;
    if (e.local == 't') b.write(e.text);
    for (final c in e.elements) {
      walk(c);
    }
  }

  walk(si);
  return b.toString();
}

List<XSheet> readXlsx(Uint8List bytes) {
  final Archive a;
  try {
    a = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('file .xlsx non valido');
  }
  final wbXml = _read(a, 'xl/workbook.xml');
  if (wbXml == null) throw const FormatException('file .xlsx senza fogli');

  final rels = <String, String>{};
  final relsXml = _read(a, 'xl/_rels/workbook.xml.rels');
  if (relsXml != null) {
    for (final r in parseXml(relsXml).children('Relationship')) {
      final id = r.attr('Id');
      final t = r.attr('Target');
      if (id != null && t != null) rels[id] = t;
    }
  }

  final shared = <String>[];
  final ssXml = _read(a, 'xl/sharedStrings.xml');
  if (ssXml != null) {
    for (final si in parseXml(ssXml).children('si')) {
      shared.add(_textOf(si));
    }
  }

  // Stili: serve solo a riconoscere le celle con una data.
  final customFmt = <int, String>{};
  final xfFmt = <int>[];
  final stXml = _read(a, 'xl/styles.xml');
  if (stXml != null) {
    final st = parseXml(stXml);
    for (final f in st.child('numFmts')?.children('numFmt') ?? const <WXml>[]) {
      final id = int.tryParse(f.attr('numFmtId') ?? '');
      final code = f.attr('formatCode');
      if (id != null && code != null) customFmt[id] = code;
    }
    for (final x in st.child('cellXfs')?.children('xf') ?? const <WXml>[]) {
      xfFmt.add(int.tryParse(x.attr('numFmtId') ?? '') ?? 0);
    }
  }
  bool isDate(int? style) {
    if (style == null || style < 0 || style >= xfFmt.length) return false;
    final id = xfFmt[style];
    return isDateFormat(id, customFmt[id]);
  }

  final sheets = <XSheet>[];
  final wb = parseXml(wbXml);
  for (final sh in wb.child('sheets')?.children('sheet') ?? const <WXml>[]) {
    if (sh.attr('state') == 'hidden' || sh.attr('state') == 'veryHidden') continue;
    final id = sh.attr('id');
    var target = id == null ? null : rels[id];
    if (target == null) continue;
    target = target.startsWith('/') ? target.substring(1) : 'xl/$target';
    final xml = _read(a, target);
    if (xml == null) continue;
    final sheet = XSheet(sh.attr('name') ?? 'Foglio');
    final root = parseXml(xml);
    var rowNo = -1;
    for (final row in root.child('sheetData')?.children('row') ?? const <WXml>[]) {
      final rn = int.tryParse(row.attr('r') ?? '');
      rowNo = rn != null ? rn - 1 : rowNo + 1;
      var colNo = -1;
      for (final c in row.children('c')) {
        final ref = c.attr('r') == null ? null : _cellRef(c.attr('r')!);
        if (ref != null) {
          colNo = ref.$2;
        } else {
          colNo++;
        }
        final t = c.attr('t');
        final v = c.child('v')?.text ?? '';
        XCell? cell;
        switch (t) {
          case 's':
            final i = int.tryParse(v);
            if (i != null && i >= 0 && i < shared.length) cell = XCell(shared[i]);
          case 'str':
          case 'e':
            cell = XCell(v);
          case 'b':
            cell = XCell(v == '1' ? 'VERO' : 'FALSO');
          case 'inlineStr':
            final is_ = c.child('is');
            if (is_ != null) cell = XCell(_textOf(is_));
          default:
            final n = double.tryParse(v);
            if (n != null) {
              final style = int.tryParse(c.attr('s') ?? '');
              cell = XCell(isDate(style) ? formatExcelDate(n) : formatNumber(n),
                  numeric: true);
            } else if (v.isNotEmpty) {
              cell = XCell(v);
            }
        }
        if (cell != null) sheet.set(rowNo, colNo, cell);
      }
    }
    for (final m in root.child('mergeCells')?.children('mergeCell') ?? const <WXml>[]) {
      final parts = (m.attr('ref') ?? '').split(':');
      if (parts.length != 2) continue;
      final p = _cellRef(parts[0]);
      final q = _cellRef(parts[1]);
      if (p != null && q != null) sheet.merges.add((p.$1, p.$2, q.$1, q.$2));
    }
    if (!sheet.isEmpty) sheets.add(sheet);
  }
  if (sheets.isEmpty) throw const FormatException('il foglio non contiene dati');
  return sheets;
}

// ----------------------------------------------------------------------- xls

class _Rec {
  _Rec(this.id, this.offset, this.data);

  final int id;
  final int offset;
  final Uint8List data;
}

int _u16(Uint8List d, int o) => d[o] | d[o + 1] << 8;
int _u32(Uint8List d, int o) =>
    (d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24) & 0xFFFFFFFF;

double _rk(int rk) {
  double v;
  if (rk & 2 != 0) {
    v = (rk.toSigned(32) >> 2).toDouble();
  } else {
    final bd = ByteData(8);
    bd.setUint32(0, 0, Endian.little);
    bd.setUint32(4, rk & 0xFFFFFFFC, Endian.little);
    v = bd.getFloat64(0, Endian.little);
  }
  if (rk & 1 != 0) v /= 100;
  return v;
}

String _chars(Uint8List d, int off, int cch, bool compressed) {
  final b = StringBuffer();
  if (compressed) {
    for (var i = 0; i < cch && off + i < d.length; i++) {
      b.writeCharCode(d[off + i]);
    }
  } else {
    for (var i = 0; i < cch && off + 2 * i + 1 < d.length; i++) {
      b.writeCharCode(_u16(d, off + 2 * i));
    }
  }
  return b.toString();
}

/// Legge le stringhe condivise (SST), che possono continuare nei record CONTINUE.
class _Sst {
  _Sst(this.segs);

  final List<Uint8List> segs;
  int si = 0;
  int pos = 0;

  bool get done => si >= segs.length;

  void _norm() {
    while (si < segs.length && pos >= segs[si].length) {
      si++;
      pos = 0;
    }
  }

  int u8() {
    _norm();
    if (si >= segs.length) throw const FormatException('fine anticipata');
    return segs[si][pos++];
  }

  int u16() => u8() | u8() << 8;
  int u32() => u16() | u16() << 16;

  void skip(int n) {
    var left = n;
    while (left > 0 && si < segs.length) {
      final room = segs[si].length - pos;
      if (room <= 0) {
        si++;
        pos = 0;
        continue;
      }
      final k = room < left ? room : left;
      pos += k;
      left -= k;
    }
  }

  String chars(int cch, bool compressed) {
    final b = StringBuffer();
    var comp = compressed;
    for (var i = 0; i < cch; i++) {
      if (si < segs.length && pos >= segs[si].length) {
        // La stringa continua nel record dopo, che riparte con un byte di tipo.
        si++;
        pos = 0;
        if (si >= segs.length) break;
        comp = (segs[si][0] & 1) == 0;
        pos = 1;
      }
      if (si >= segs.length) break;
      if (comp) {
        b.writeCharCode(segs[si][pos++]);
      } else {
        final lo = u8();
        final hi = u8();
        b.writeCharCode(lo | hi << 8);
      }
    }
    return b.toString();
  }
}

List<String> _readSst(List<Uint8List> segs) {
  final out = <String>[];
  if (segs.isEmpty || segs.first.length < 8) return out;
  final r = _Sst(segs)..pos = 8;
  final unique = _u32(segs.first, 4);
  try {
    for (var i = 0; i < unique && !r.done; i++) {
      final cch = r.u16();
      final flags = r.u8();
      final rich = flags & 8 != 0;
      final ext = flags & 4 != 0;
      final runs = rich ? r.u16() : 0;
      final extLen = ext ? r.u32() : 0;
      out.add(r.chars(cch, flags & 1 == 0));
      r.skip(runs * 4 + extLen);
    }
  } catch (_) {
    // si tengono le stringhe lette finora
  }
  return out;
}

/// Legge i fogli dal flusso "Workbook" di un `.xls` (BIFF8), senza il
/// contenitore.
List<XSheet> readXlsWorkbookStream(Uint8List wb) {
  final recs = <_Rec>[];
  var o = 0;
  while (o + 4 <= wb.length) {
    final id = _u16(wb, o);
    final len = _u16(wb, o + 2);
    if (o + 4 + len > wb.length) break;
    recs.add(_Rec(id, o, Uint8List.sublistView(wb, o + 4, o + 4 + len)));
    o += 4 + len;
  }

  // Stringhe condivise, formati e stili.
  var sst = <String>[];
  final sstSegs = <Uint8List>[];
  final formats = <int, String>{};
  final xfFmt = <int>[];
  final sheetDefs = <(String, int, int)>[]; // nome, posizione, tipo
  var inSst = false;
  for (final r in recs) {
    if (r.id == 0x00FC) {
      sstSegs.add(r.data);
      inSst = true;
      continue;
    }
    if (r.id == 0x003C && inSst) {
      sstSegs.add(r.data);
      continue;
    }
    inSst = false;
    switch (r.id) {
      case 0x041E:
        if (r.data.length >= 5) {
          final cch = _u16(r.data, 2);
          final f = r.data[4];
          formats[_u16(r.data, 0)] = _chars(r.data, 5, cch, f & 1 == 0);
        }
      case 0x00E0:
        if (r.data.length >= 4) xfFmt.add(_u16(r.data, 2));
      case 0x0085:
        if (r.data.length >= 8) {
          final cch = r.data[6];
          final f = r.data[7];
          sheetDefs.add((_chars(r.data, 8, cch, f & 1 == 0), _u32(r.data, 0), r.data[5]));
        }
    }
  }
  sst = _readSst(sstSegs);

  bool isDate(int ixfe) {
    if (ixfe < 0 || ixfe >= xfFmt.length) return false;
    final id = xfFmt[ixfe];
    return isDateFormat(id, formats[id]);
  }

  XCell number(double v, int ixfe) =>
      XCell(isDate(ixfe) ? formatExcelDate(v) : formatNumber(v), numeric: true);

  final byOffset = <int, int>{};
  for (var i = 0; i < recs.length; i++) {
    byOffset[recs[i].offset] = i;
  }

  final sheets = <XSheet>[];
  for (final def in sheetDefs) {
    if (def.$3 != 0) continue; // solo i fogli di calcolo, non i grafici
    final start = byOffset[def.$2];
    if (start == null) continue;
    final sheet = XSheet(def.$1);
    var depth = 0;
    int? formulaRow;
    int? formulaCol;
    for (var i = start; i < recs.length; i++) {
      final r = recs[i];
      final d = r.data;
      if (r.id == 0x0809) {
        depth++;
        continue;
      }
      if (r.id == 0x000A) {
        depth--;
        if (depth <= 0) break;
        continue;
      }
      if (depth != 1) continue;
      switch (r.id) {
        case 0x00FD: // LABELSST
          if (d.length >= 10) {
            final idx = _u32(d, 6);
            if (idx < sst.length) {
              sheet.set(_u16(d, 0), _u16(d, 2), XCell(sst[idx]));
            }
          }
        case 0x0204: // LABEL
          if (d.length >= 9) {
            final cch = _u16(d, 6);
            sheet.set(_u16(d, 0), _u16(d, 2),
                XCell(_chars(d, 9, cch, d[8] & 1 == 0)));
          }
        case 0x0203: // NUMBER
          if (d.length >= 14) {
            final bd = ByteData.sublistView(d, 6, 14);
            sheet.set(_u16(d, 0), _u16(d, 2),
                number(bd.getFloat64(0, Endian.little), _u16(d, 4)));
          }
        case 0x027E: // RK
          if (d.length >= 10) {
            sheet.set(_u16(d, 0), _u16(d, 2), number(_rk(_u32(d, 6)), _u16(d, 4)));
          }
        case 0x00BD: // MULRK
          if (d.length >= 6) {
            final row = _u16(d, 0);
            final first = _u16(d, 2);
            final n = (d.length - 6) ~/ 6;
            for (var k = 0; k < n; k++) {
              final at = 4 + k * 6;
              sheet.set(row, first + k, number(_rk(_u32(d, at + 2)), _u16(d, at)));
            }
          }
        case 0x0006: // FORMULA: il risultato salvato nel file
          if (d.length >= 14) {
            final row = _u16(d, 0);
            final col = _u16(d, 2);
            formulaRow = null;
            if (d[12] == 0xFF && d[13] == 0xFF) {
              final type = d[6];
              if (type == 0) {
                formulaRow = row;
                formulaCol = col;
              } else if (type == 1) {
                sheet.set(row, col, XCell(d[8] != 0 ? 'VERO' : 'FALSO'));
              } else if (type == 2) {
                sheet.set(row, col, const XCell('#ERRORE'));
              }
            } else {
              final bd = ByteData.sublistView(d, 6, 14);
              sheet.set(row, col, number(bd.getFloat64(0, Endian.little), _u16(d, 4)));
            }
          }
        case 0x0207: // STRING: testo risultato della formula precedente
          if (formulaRow != null && d.length >= 3) {
            final cch = _u16(d, 0);
            sheet.set(formulaRow, formulaCol!,
                XCell(_chars(d, 3, cch, d[2] & 1 == 0)));
            formulaRow = null;
          }
        case 0x0205: // BOOLERR
          if (d.length >= 8) {
            sheet.set(_u16(d, 0), _u16(d, 2),
                XCell(d[7] != 0 ? '#ERRORE' : (d[6] != 0 ? 'VERO' : 'FALSO')));
          }
        case 0x00E5: // MERGEDCELLS
          if (d.length >= 2) {
            final n = _u16(d, 0);
            for (var k = 0; k < n && 2 + k * 8 + 8 <= d.length; k++) {
              final at = 2 + k * 8;
              sheet.merges.add((_u16(d, at), _u16(d, at + 4), _u16(d, at + 2), _u16(d, at + 6)));
            }
          }
      }
    }
    if (!sheet.isEmpty) sheets.add(sheet);
  }
  if (sheets.isEmpty) throw const FormatException('il foglio non contiene dati');
  return sheets;
}

List<XSheet> readXls(Uint8List bytes) {
  final cfb = Cfb(bytes);
  final wb = cfb.stream('Workbook') ?? cfb.stream('Book');
  if (wb == null) throw const FormatException('file .xls senza dati');
  return readXlsWorkbookStream(wb);
}

// ----------------------------------------------------------------------- csv

List<XSheet> readCsv(Uint8List bytes) {
  String text;
  try {
    text = utf8.decode(bytes);
  } catch (_) {
    text = latin1.decode(bytes);
  }
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  final firstLine = text.split('\n').first;
  var delim = ',';
  var best = -1;
  for (final d in const [',', ';', '\t']) {
    final n = d.allMatches(firstLine).length;
    if (n > best) {
      best = n;
      delim = d;
    }
  }
  final sheet = XSheet('CSV');
  var row = 0;
  var col = 0;
  final cell = StringBuffer();
  var inQuotes = false;
  var wasQuoted = false;

  void endCell() {
    final t = cell.toString();
    final numeric = !wasQuoted && double.tryParse(t.replaceAll(',', '.')) != null;
    sheet.set(row, col, XCell(t, numeric: numeric));
    cell.clear();
    wasQuoted = false;
    col++;
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
      wasQuoted = true;
    } else if (c == delim) {
      endCell();
    } else if (c == '\n') {
      endCell();
      row++;
      col = 0;
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || col > 0) endCell();
  if (sheet.isEmpty) throw const FormatException('il file non contiene dati');
  return [sheet];
}
