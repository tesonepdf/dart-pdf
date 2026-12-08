import 'dart:convert' show latin1;
import 'dart:math' as math;
import 'dart:typed_data';

import 'word_docx.dart' show countWords;
import 'word_model.dart';

/// Lettura dei formati senza struttura moderna: `.doc` (Word 97-2003, solo
/// testo e paragrafi) e RTF (con grassetto, corsivo, sottolineato, dimensione,
/// colore, allineamento, rientri e spaziature).

WPara _p(List<WRun> runs, {bool pageBreakBefore = false}) =>
    WPara(runs, after: 3, pageBreakBefore: pageBreakBefore);

const Map<int, int> _winAnsi = {
  0x20AC: 0x80,
  0x201A: 0x82,
  0x0192: 0x83,
  0x201E: 0x84,
  0x2026: 0x85,
  0x2020: 0x86,
  0x2021: 0x87,
  0x02C6: 0x88,
  0x2030: 0x89,
  0x0160: 0x8A,
  0x2039: 0x8B,
  0x0152: 0x8C,
  0x017D: 0x8E,
  0x2018: 0x91,
  0x2019: 0x92,
  0x201C: 0x93,
  0x201D: 0x94,
  0x2022: 0x95,
  0x2013: 0x96,
  0x2014: 0x97,
  0x02DC: 0x98,
  0x2122: 0x99,
  0x0161: 0x9A,
  0x203A: 0x9B,
  0x0153: 0x9C,
  0x017E: 0x9E,
  0x0178: 0x9F,
};

final Map<int, int> _fromWinAnsi = {
  for (final e in _winAnsi.entries) e.value: e.key,
};

String _decodeCp1252(Uint8List bytes, int start, int end) {
  final out = StringBuffer();
  for (var i = start; i < end && i < bytes.length; i++) {
    final b = bytes[i];
    out.writeCharCode(b >= 0x80 && b < 0xA0 ? (_fromWinAnsi[b] ?? 0x20) : b);
  }
  return out.toString();
}


// ---------------------------------------------------------------------------
// .doc (contenitore OLE + flusso WordDocument)

class _Cfb {
  _Cfb(this.b) {
    if (b.length < 512) throw const FormatException('file .doc non valido');
    sector = 1 << _u16(0x1E);
    mini = 1 << _u16(0x20);
    cutoff = _u32(0x38);
    final fat = <int>[];
    final difat = <int>[
      for (var i = 0; i < 109; i++) _u32(0x4C + i * 4),
    ];
    var next = _u32(0x44);
    final nDifat = _u32(0x48);
    for (var i = 0; i < nDifat && next < 0xFFFFFFF0; i++) {
      final off = _off(next);
      for (var j = 0; j < sector ~/ 4 - 1; j++) {
        difat.add(_u32(off + j * 4));
      }
      next = _u32(off + sector - 4);
    }
    for (final s in difat) {
      if (s >= 0xFFFFFFF0) continue;
      final off = _off(s);
      if (off + sector > b.length) continue;
      for (var j = 0; j < sector ~/ 4; j++) {
        fat.add(_u32(off + j * 4));
      }
    }
    this.fat = fat;
    final dir = _chain(_u32(0x30));
    for (var o = 0; o + 128 <= dir.length; o += 128) {
      final len = dir[o + 0x40] | dir[o + 0x41] << 8;
      if (len < 2) continue;
      final name = String.fromCharCodes([
        for (var i = 0; i < len - 2; i += 2) dir[o + i] | dir[o + i + 1] << 8,
      ]);
      final type = dir[o + 0x42];
      final start = _rd32(dir, o + 0x74);
      final size = _rd32(dir, o + 0x78);
      entries[name] = (start: start, size: size);
      if (type == 5) root = (start: start, size: size);
    }
    final mf = _u32(0x3C);
    if (mf < 0xFFFFFFF0) {
      final m = _chain(mf);
      miniFat = [for (var i = 0; i + 4 <= m.length; i += 4) _rd32(m, i)];
    }
  }

  final Uint8List b;
  late final int sector;
  late final int mini;
  late final int cutoff;
  late final List<int> fat;
  List<int> miniFat = const [];
  final Map<String, ({int start, int size})> entries = {};
  ({int start, int size})? root;
  Uint8List? _miniStream;

  int _u16(int o) => b[o] | b[o + 1] << 8;
  int _u32(int o) => _rd32(b, o);
  static int _rd32(List<int> d, int o) =>
      (d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24) & 0xFFFFFFFF;
  int _off(int s) => (s + 1) * sector;

  Uint8List _chain(int start) {
    final out = BytesBuilder(copy: false);
    var s = start;
    for (var n = 0; s < 0xFFFFFFF0 && n < 4000000; n++) {
      final o = _off(s);
      if (o + sector > b.length) {
        if (o < b.length) out.add(b.sublist(o));
        break;
      }
      out.add(Uint8List.sublistView(b, o, o + sector));
      if (s >= fat.length) break;
      s = fat[s];
    }
    return out.takeBytes();
  }

  Uint8List? stream(String name) {
    final e = entries[name];
    if (e == null) return null;
    if (e.size < cutoff) {
      _miniStream ??= root == null ? Uint8List(0) : _chain(root!.start);
      final ms = _miniStream!;
      final out = BytesBuilder(copy: false);
      var s = e.start;
      for (var n = 0; s < 0xFFFFFFF0 && n < 1000000; n++) {
        final o = s * mini;
        if (o + mini > ms.length) break;
        out.add(Uint8List.sublistView(ms, o, o + mini));
        if (s >= miniFat.length) break;
        s = miniFat[s];
      }
      final all = out.takeBytes();
      return Uint8List.sublistView(all, 0, math.min(e.size, all.length));
    }
    final all = _chain(e.start);
    return Uint8List.sublistView(all, 0, math.min(e.size, all.length));
  }
}

List<WPara> _docParagraphs(Uint8List bytes) {
  final cfb = _Cfb(bytes);
  final word = cfb.stream('WordDocument');
  if (word == null || word.length < 0x200) {
    throw const FormatException('file .doc senza testo');
  }
  int u16(int o) => word[o] | word[o + 1] << 8;
  int u32(int o) =>
      (word[o] | word[o + 1] << 8 | word[o + 2] << 16 | word[o + 3] << 24) &
      0xFFFFFFFF;
  if (u16(0) != 0xA5EC) throw const FormatException('file .doc non valido');
  final flags = u16(0x0A);
  if (flags & 0x0100 != 0) {
    throw const FormatException('il file .doc e\' protetto da password');
  }
  final nFib = u16(2);
  var raw = '';
  if (nFib >= 0xC1) {
    final table = cfb.stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
    if (table != null && word.length > 0x1AA) {
      final ccpText = u32(0x4C);
      final fcClx = u32(0x1A2);
      final lcbClx = u32(0x1A6);
      raw = _docPieces(word, table, fcClx, lcbClx, ccpText);
    }
  }
  if (raw.isEmpty) {
    // Word 6/95, o tabella dei pezzi illeggibile: testo a 8 bit continuo.
    final fcMin = u32(0x18);
    final fcMac = u32(0x1C);
    if (fcMac > fcMin && fcMin < word.length) {
      raw = _decodeCp1252(word, fcMin, math.min(fcMac, word.length));
    }
  }
  if (raw.trim().isEmpty) {
    throw const FormatException('il documento non contiene testo');
  }
  return _docTextToParagraphs(raw);
}

String _docPieces(
    Uint8List word, Uint8List table, int fcClx, int lcbClx, int ccpText) {
  if (fcClx + lcbClx > table.length || lcbClx < 5) return '';
  int u32(Uint8List d, int o) =>
      (d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24) & 0xFFFFFFFF;
  var p = fcClx;
  final end = fcClx + lcbClx;
  while (p < end && table[p] == 0x01) {
    final cb = table[p + 1] | table[p + 2] << 8;
    p += 3 + cb;
  }
  if (p >= end || table[p] != 0x02) return '';
  final lcb = u32(table, p + 1);
  final plc = p + 5;
  final n = (lcb - 4) ~/ 12;
  if (n <= 0 || plc + lcb > table.length) return '';
  final out = StringBuffer();
  for (var i = 0; i < n; i++) {
    final cpStart = u32(table, plc + i * 4);
    var cpEnd = u32(table, plc + (i + 1) * 4);
    if (cpStart >= ccpText) break;
    if (cpEnd > ccpText) cpEnd = ccpText;
    final count = cpEnd - cpStart;
    if (count <= 0) continue;
    final pcd = plc + (n + 1) * 4 + i * 8;
    final fc = u32(table, pcd + 2);
    if (fc & 0x40000000 != 0) {
      final off = (fc & 0x3FFFFFFF) ~/ 2;
      out.write(_decodeCp1252(word, off, math.min(off + count, word.length)));
    } else {
      final off = fc;
      for (var j = 0; j < count; j++) {
        final o = off + j * 2;
        if (o + 1 >= word.length) break;
        out.writeCharCode(word[o] | word[o + 1] << 8);
      }
    }
  }
  return out.toString();
}

List<WPara> _docTextToParagraphs(String raw) {
  // Campi: si tiene il risultato (dopo 0x14), non il codice (0x13..0x14).
  final text = StringBuffer();
  final inCode = <bool>[];
  for (final r in raw.runes) {
    switch (r) {
      case 0x13:
        inCode.add(true);
      case 0x14:
        if (inCode.isNotEmpty) inCode[inCode.length - 1] = false;
      case 0x15:
        if (inCode.isNotEmpty) inCode.removeLast();
      default:
        if (inCode.any((c) => c)) continue;
        text.writeCharCode(r);
    }
  }
  final out = <WPara>[];
  var pageBreak = false;
  for (var line in text.toString().split(RegExp('[\r\u000B]'))) {
    line = line
        .replaceAll('\u0007', '\t')
        .replaceAll('\u001E', '-')
        .replaceAll(RegExp('[\u0001\u0008\u001F]'), '');
    if (line.contains('\u000C')) {
      final parts = line.split('\u000C');
      for (var i = 0; i < parts.length; i++) {
        if (i > 0) pageBreak = true;
        if (parts[i].trim().isNotEmpty || i == parts.length - 1) {
          out.add(_p(
              parts[i].trim().isEmpty ? const [] : [WRun(parts[i].trimRight())],
              pageBreakBefore: pageBreak));
          pageBreak = false;
        }
      }
      continue;
    }
    out.add(_p(line.trim().isEmpty ? const [] : [WRun(line.trimRight())],
        pageBreakBefore: pageBreak));
    pageBreak = false;
  }
  return out;
}


/// Legge un `.doc`: prima con la struttura vera di Word (tabelle, bordi,
/// larghezze, grassetto, allineamento, rientri); se qualcosa non torna, solo
/// il testo dei paragrafi.
WDoc parseDoc(Uint8List bytes, WordReport report) {
  try {
    final structured = _parseDocStructured(bytes, report);
    if (structured != null) return structured;
  } catch (_) {
    // si ripiega sul solo testo
  }
  // Il tentativo fallito potrebbe aver contato qualcosa.
  report
    ..paragraphs = 0
    ..tables = 0
    ..words = 0
    ..chars = 0
    ..sourceChars.clear();
  final paras = _docParagraphs(bytes);
  for (final p in paras) {
    countWords(p.runs, report);
  }
  report.paragraphs = paras.length;
  report.notes.add('file .doc letto solo come testo');
  return WDoc(paras);
}

// ---------------------------------------------------------------------------
// RTF

class _Rs {
  bool bold = false;
  bool italic = false;
  bool underline = false;
  bool strike = false;
  double? size;
  int color = 0;
  WFamily? family;
  bool skip = false;
  int uc = 1;

  _Rs copy() => _Rs()
    ..bold = bold
    ..italic = italic
    ..underline = underline
    ..strike = strike
    ..size = size
    ..color = color
    ..family = family
    ..skip = skip
    ..uc = uc;
}

WFamily _rtfFamily(String name, String controls) {
  final n = name.toLowerCase();
  if (n.contains('courier') || n.contains('consolas') || n.contains('mono')) {
    return WFamily.mono;
  }
  if (n.contains('times') || n.contains('serif') && !n.contains('sans') ||
      n.contains('georgia') || n.contains('cambria') || n.contains('garamond')) {
    return WFamily.serif;
  }
  if (controls.contains('\\fmodern')) return WFamily.mono;
  if (controls.contains('\\froman')) return WFamily.serif;
  return WFamily.sans;
}

/// Contenuto del gruppo che comincia con [name] (es. `\fonttbl`), o null.
String? _rtfGroup(String s, String name) {
  final i = s.indexOf(name);
  if (i < 0) return null;
  var depth = 0;
  var start = s.lastIndexOf('{', i);
  if (start < 0) return null;
  for (var k = start; k < s.length; k++) {
    final c = s[k];
    if (c == '\\') {
      k++;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) return s.substring(start, k + 1);
    }
  }
  return null;
}

/// Legge un file RTF.
WDoc parseRtf(Uint8List bytes, WordReport report) {
  final s = latin1.decode(bytes, allowInvalid: true);

  final fonts = <int, WFamily>{};
  final fontTbl = _rtfGroup(s, '\\fonttbl');
  if (fontTbl != null) {
    for (final m in RegExp(r'\{\\f(\d+)((?:\\[a-z]+-?\d*\s?)*)([^;{}]*);')
        .allMatches(fontTbl)) {
      fonts[int.parse(m[1]!)] = _rtfFamily(m[3] ?? '', m[2] ?? '');
    }
  }
  final colors = <int>[0];
  final colorTbl = _rtfGroup(s, '\\colortbl');
  if (colorTbl != null) {
    final body = colorTbl.substring(colorTbl.indexOf('colortbl') + 8, colorTbl.length - 1);
    final entries = body.split(';');
    colors.clear();
    for (var i = 0; i < entries.length - 1; i++) {
      final e = entries[i];
      int part(String k) =>
          int.tryParse(RegExp('\\\\$k(\\d+)').firstMatch(e)?[1] ?? '') ?? 0;
      colors.add(e.contains('red') ? (part('red') << 16 | part('green') << 8 | part('blue')) : 0);
    }
  }

  const skipDest = {
    'fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'header', 'footer',
    'headerl', 'headerr', 'footerl', 'footerr', 'object', 'themedata',
    'colorschememapping', 'latentstyles', 'datastore', 'listtable',
    'listoverridetable', 'rsidtbl', 'generator', 'xmlnstbl', 'fchars', 'lchars',
  };

  final stack = <_Rs>[];
  var st = _Rs();
  var align = WAlign.left;
  var left = 0.0, right = 0.0, first = 0.0, before = 0.0, after = 3.0;
  final runs = <WRun>[];
  final buf = StringBuffer();
  final paras = <WPara>[];
  var pageNext = false;
  var pendingSkip = 0;

  void flush() {
    if (buf.isEmpty) return;
    runs.add(WRun(
      buf.toString(),
      bold: st.bold,
      italic: st.italic,
      underline: st.underline,
      strike: st.strike,
      color: st.color < colors.length ? colors[st.color] : 0,
      size: st.size,
      family: st.family,
    ));
    buf.clear();
  }

  void endPara() {
    flush();
    paras.add(WPara(
      List<WRun>.of(runs),
      align: align,
      left: left,
      right: right,
      first: first,
      before: before,
      after: after,
      pageBreakBefore: pageNext,
    ));
    runs.clear();
    pageNext = false;
  }

  var i = 0;
  final n = s.length;
  while (i < n) {
    final c = s[i];
    if (c == '{') {
      flush();
      stack.add(st);
      st = st.copy();
      i++;
      if (i + 1 < n && s[i] == '\\' && s[i + 1] == '*') st.skip = true;
    } else if (c == '}') {
      flush();
      if (stack.isNotEmpty) st = stack.removeLast();
      i++;
    } else if (c == '\\') {
      i++;
      if (i >= n) break;
      final d = s[i];
      if (d == '\\' || d == '{' || d == '}') {
        if (!st.skip) {
          if (pendingSkip > 0) {
            pendingSkip--;
          } else {
            buf.write(d);
          }
        }
        i++;
      } else if (d == '\'') {
        final hex = i + 3 <= n ? int.tryParse(s.substring(i + 1, i + 3), radix: 16) : null;
        i += 3;
        if (pendingSkip > 0) {
          pendingSkip--;
        } else if (!st.skip && hex != null) {
          buf.write(_decodeCp1252(Uint8List.fromList([hex]), 0, 1));
        }
      } else if (d == '~') {
        if (!st.skip) buf.write('\u00A0');
        i++;
      } else if (d == '-' || d == '_' || d == '*') {
        i++;
      } else if (d == '\n' || d == '\r') {
        if (!st.skip) {
          endPara();
        }
        i++;
      } else if (_isAlpha(d)) {
        var j = i;
        while (j < n && _isAlpha(s[j])) {
          j++;
        }
        final word = s.substring(i, j);
        var k = j;
        if (k < n && (s[k] == '-' || _isDigit(s[k]))) {
          k++;
          while (k < n && _isDigit(s[k])) {
            k++;
          }
        }
        final param = int.tryParse(s.substring(j, k));
        i = k;
        if (i < n && s[i] == ' ') i++;
        if (skipDest.contains(word)) st.skip = true;
        if (st.skip) continue;
        switch (word) {
          case 'par':
          case 'sect':
          case 'row':
            endPara();
          case 'pard':
            align = WAlign.left;
            left = 0;
            right = 0;
            first = 0;
            before = 0;
            after = 3;
          case 'plain':
            flush();
            st.bold = false;
            st.italic = false;
            st.underline = false;
            st.strike = false;
            st.size = null;
            st.color = 0;
          case 'b':
            flush();
            st.bold = param != 0;
          case 'i':
            flush();
            st.italic = param != 0;
          case 'ul':
          case 'uld':
          case 'uldb':
          case 'ulw':
            flush();
            st.underline = param != 0;
          case 'ulnone':
            flush();
            st.underline = false;
          case 'strike':
            flush();
            st.strike = param != 0;
          case 'fs':
            flush();
            if (param != null) st.size = param / 2;
          case 'cf':
            flush();
            st.color = param ?? 0;
          case 'f':
            flush();
            st.family = param == null ? null : fonts[param];
          case 'qc':
            align = WAlign.center;
          case 'qr':
            align = WAlign.right;
          case 'qj':
            align = WAlign.justify;
          case 'ql':
            align = WAlign.left;
          case 'li':
            left = (param ?? 0) / 20;
          case 'ri':
            right = (param ?? 0) / 20;
          case 'fi':
            first = (param ?? 0) / 20;
          case 'sb':
            before = (param ?? 0) / 20;
          case 'sa':
            after = (param ?? 0) / 20;
          case 'tab':
          case 'cell':
            buf.write('\t');
          case 'line':
            buf.write('\n');
          case 'page':
            endPara();
            pageNext = true;
          case 'emdash':
            buf.write('\u2014');
          case 'endash':
            buf.write('\u2013');
          case 'bullet':
            buf.write('\u2022');
          case 'lquote':
            buf.write('\u2018');
          case 'rquote':
            buf.write('\u2019');
          case 'ldblquote':
            buf.write('\u201C');
          case 'rdblquote':
            buf.write('\u201D');
          case 'uc':
            st.uc = param ?? 1;
          case 'u':
            if (param != null) {
              buf.writeCharCode(param < 0 ? param + 65536 : param);
              pendingSkip = st.uc;
            }
        }
      } else {
        i++;
      }
    } else if (c == '\r' || c == '\n') {
      i++;
    } else {
      if (!st.skip) {
        if (pendingSkip > 0) {
          pendingSkip--;
        } else {
          buf.write(c);
        }
      }
      i++;
    }
  }
  if (buf.isNotEmpty || runs.isNotEmpty) endPara();
  if (paras.every((p) => p.runs.isEmpty)) {
    throw const FormatException('il documento non contiene testo');
  }
  for (final p in paras) {
    countWords(p.runs, report);
  }
  report.paragraphs = paras.length;
  return WDoc(paras, defaultSize: 12);
}

bool _isAlpha(String c) {
  final u = c.codeUnitAt(0) | 0x20;
  return u >= 0x61 && u <= 0x7A;
}

bool _isDigit(String c) {
  final u = c.codeUnitAt(0);
  return u >= 0x30 && u <= 0x39;
}


// ---------------------------------------------------------------------------
// .doc con struttura: formattazione di paragrafi e caratteri, tabelle

class _Piece {
  _Piece(this.cpStart, this.cpEnd, this.byteStart, this.bpc);

  final int cpStart;
  final int cpEnd;

  /// Posizione nel flusso WordDocument e byte per carattere (1 compresso, 2).
  final int byteStart;
  final int bpc;
}

class _Cp {
  bool? bold;
  bool? italic;
  bool? strike;
  bool underline = false;
  double? size;
  int? ico;
}

class _Tc {
  bool firstMerged = false;
  bool merged = false;
  bool vertMerge = false;
  bool vertRestart = false;
  int vAlign = 0;
  WBorder? top;
  WBorder? left;
  WBorder? bottom;
  WBorder? right;
}

class _TDef {
  _TDef(this.bounds, this.tcs);

  final List<int> bounds;
  final List<_Tc> tcs;
}

class _Pp {
  bool inTable = false;
  bool ttp = false;
  int? jc;
  double? left;
  double? right;
  double? first;
  double? before;
  double? after;
  double? lineMult;
  double? lineExact;
  bool lineAtLeast = false;
  _TDef? tdef;
}

class _RowData {
  _RowData(this.bounds, this.tcs, this.cells);

  final List<int> bounds;
  final List<_Tc> tcs;
  final List<List<WPara>> cells;
}

int _u16(Uint8List d, int o) => d[o] | d[o + 1] << 8;

int _s16(Uint8List d, int o) {
  final v = _u16(d, o);
  return v >= 0x8000 ? v - 0x10000 : v;
}

int _u32(Uint8List d, int o) =>
    (d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24) & 0xFFFFFFFF;

/// Colori Word (indice `ico`) in 0xRRGGBB.
const List<int> _icoColors = [
  0x000000, 0x000000, 0x0000FF, 0x00FFFF, 0x00FF00, 0xFF00FF, 0xFF0000, //
  0xFFFF00, 0xFFFFFF, 0x000080, 0x008080, 0x008000, 0x800080, 0x800000,
  0x808000, 0x808080, 0xC0C0C0,
];

List<_Piece>? _docPieceList(Uint8List table, int fcClx, int lcbClx, int ccpText) {
  if (fcClx + lcbClx > table.length || lcbClx < 5) return null;
  var p = fcClx;
  final end = fcClx + lcbClx;
  while (p < end && table[p] == 0x01) {
    p += 3 + _u16(table, p + 1);
  }
  if (p >= end || table[p] != 0x02) return null;
  final lcb = _u32(table, p + 1);
  final plc = p + 5;
  final n = (lcb - 4) ~/ 12;
  if (n <= 0 || plc + lcb > table.length) return null;
  final out = <_Piece>[];
  for (var i = 0; i < n; i++) {
    final cpStart = _u32(table, plc + i * 4);
    var cpEnd = _u32(table, plc + (i + 1) * 4);
    if (cpStart >= ccpText) break;
    if (cpEnd > ccpText) cpEnd = ccpText;
    if (cpEnd <= cpStart) continue;
    final fc = _u32(table, plc + (n + 1) * 4 + i * 8 + 2);
    if (fc & 0x40000000 != 0) {
      out.add(_Piece(cpStart, cpEnd, (fc & 0x3FFFFFFF) ~/ 2, 1));
    } else {
      out.add(_Piece(cpStart, cpEnd, fc, 2));
    }
  }
  return out.isEmpty ? null : out;
}

/// Gli intervalli di caratteri (cp) che corrispondono a [fcA, fcB) del file.
Iterable<(int, int)> _fcToCp(List<_Piece> pieces, int fcA, int fcB) sync* {
  for (final p in pieces) {
    final byteEnd = p.byteStart + (p.cpEnd - p.cpStart) * p.bpc;
    final a = math.max(fcA, p.byteStart);
    final b = math.min(fcB, byteEnd);
    if (a >= b) continue;
    yield (
      p.cpStart + (a - p.byteStart) ~/ p.bpc,
      p.cpStart + (b - p.byteStart) ~/ p.bpc,
    );
  }
}

/// Lunghezza dell'operando di uno sprm in posizione [i], o -1 se il gruppo
/// finisce prima.
int _sprmSize(Uint8List g, int i, int op) {
  switch (op >> 13) {
    case 0:
    case 1:
      return 1;
    case 2:
    case 4:
    case 5:
      return 2;
    case 3:
      return 4;
    case 7:
      return 3;
  }
  if (op == 0xD608) {
    // Tabella: il numero di celle dice quanto e' lungo l'operando.
    if (i + 5 > g.length) return -1;
    final itc = g[i + 4];
    return 2 + 1 + (itc + 1) * 2 + itc * 20;
  }
  if (i + 3 > g.length) return -1;
  return 1 + g[i + 2];
}

/// Le istruzioni di formattazione (sprm) di un gruppo: (codice, posizione
/// dell'operando, lunghezza dell'operando).
List<(int, int, int)> _sprms(Uint8List g) {
  final out = <(int, int, int)>[];
  var i = 0;
  while (i + 2 <= g.length) {
    final op = _u16(g, i);
    final size = _sprmSize(g, i, op);
    if (size < 0) break;
    if (i + 2 + size > g.length) {
      // Operando incompleto: si tiene la tabella, che si legge a campi.
      if (op == 0xD608) out.add((op, i + 2, g.length - i - 2));
      break;
    }
    out.add((op, i + 2, size));
    i += 2 + size;
  }
  return out;
}

WBorder? _brc(Uint8List g, int o) {
  if (o + 4 > g.length) return null;
  final width = g[o];
  final type = g[o + 1];
  final ico = g[o + 2];
  if (width == 0xFF || type == 0xFF || type == 0 || width == 0) return null;
  final color = ico < _icoColors.length ? _icoColors[ico] : 0;
  return WBorder(math.max(0.5, width / 8), color);
}

_TDef? _readTDef(Uint8List g, int p) {
  if (p + 3 > g.length) return null;
  final itc = g[p + 2];
  if (itc == 0 || itc > 63) return null;
  final boundsAt = p + 3;
  final tcAt = boundsAt + (itc + 1) * 2;
  if (tcAt > g.length) return null;
  final bounds = [
    for (var i = 0; i <= itc; i++) _s16(g, boundsAt + i * 2),
  ];
  final tcs = <_Tc>[];
  for (var i = 0; i < itc; i++) {
    final o = tcAt + i * 20;
    final tc = _Tc();
    if (o + 20 <= g.length) {
      final f = _u16(g, o);
      tc.firstMerged = f & 1 != 0;
      tc.merged = f & 2 != 0;
      tc.vertMerge = f & 0x20 != 0;
      tc.vertRestart = f & 0x40 != 0;
      tc.vAlign = (f >> 7) & 3;
      tc.top = _brc(g, o + 4);
      tc.left = _brc(g, o + 8);
      tc.bottom = _brc(g, o + 12);
      tc.right = _brc(g, o + 16);
    }
    tcs.add(tc);
  }
  return _TDef(bounds, tcs);
}

_Pp _readPp(Uint8List g) {
  final pp = _Pp();
  for (final (op, pos, size) in _sprms(g)) {
    if (size < 1 || pos >= g.length) continue;
    switch (op) {
      case 0x2416:
        pp.inTable = g[pos] != 0;
      case 0x2417:
        pp.ttp = g[pos] != 0;
      case 0x2403:
      case 0x2461:
        pp.jc = g[pos];
      case 0x840F:
      case 0x845E:
        if (pos + 2 <= g.length) pp.left = _s16(g, pos) / 20;
      case 0x8411:
      case 0x8460:
        if (pos + 2 <= g.length) pp.first = _s16(g, pos) / 20;
      case 0x840E:
      case 0x845D:
        if (pos + 2 <= g.length) pp.right = _s16(g, pos) / 20;
      case 0xA413:
        if (pos + 2 <= g.length) pp.before = _u16(g, pos) / 20;
      case 0xA414:
        if (pos + 2 <= g.length) pp.after = _u16(g, pos) / 20;
      case 0x6412:
        if (pos + 4 <= g.length) {
          final dya = _s16(g, pos);
          final mult = _u16(g, pos + 2);
          if (mult == 1) {
            if (dya > 0) pp.lineMult = dya / 240;
          } else if (dya < 0) {
            pp.lineExact = -dya / 20;
          } else if (dya > 0) {
            pp.lineExact = dya / 20;
            pp.lineAtLeast = true;
          }
        }
      case 0xD608:
        pp.tdef = _readTDef(g, pos);
    }
  }
  return pp;
}

_Cp _readCp(Uint8List g) {
  final c = _Cp();
  for (final (op, pos, size) in _sprms(g)) {
    if (size < 1 || pos >= g.length) continue;
    bool? flag() {
      final v = g[pos];
      if (v == 1 || v == 0x81) return true;
      if (v == 0) return false;
      return null;
    }

    switch (op) {
      case 0x0835:
        c.bold = flag();
      case 0x0836:
        c.italic = flag();
      case 0x0837:
        c.strike = flag();
      case 0x2A3E:
        c.underline = g[pos] != 0;
      case 0x4A43:
        if (pos + 2 <= g.length) c.size = _u16(g, pos) / 2;
      case 0x2A42:
        c.ico = g[pos];
    }
  }
  return c;
}

/// Legge i FKP (pagine di formattazione) di caratteri o di paragrafi: per
/// ogni intervallo del file, i suoi sprm.
List<(int, int, Uint8List)> _readFkps(
    Uint8List word, Uint8List table, int fcPlc, int lcbPlc, bool papx) {
  final out = <(int, int, Uint8List)>[];
  if (lcbPlc < 12 || fcPlc + lcbPlc > table.length) return out;
  final n = (lcbPlc - 4) ~/ 8;
  for (var i = 0; i < n; i++) {
    final pn = _u32(table, fcPlc + (n + 1) * 4 + i * 4) & 0x3FFFFF;
    final base = pn * 512;
    if (base + 512 > word.length) continue;
    final page = Uint8List.sublistView(word, base, base + 512);
    final crun = page[511];
    if (crun == 0 || (crun + 1) * 4 + crun * (papx ? 13 : 1) > 511) continue;
    for (var j = 0; j < crun; j++) {
      final fcA = _u32(page, j * 4);
      final fcB = _u32(page, (j + 1) * 4);
      Uint8List grp;
      if (papx) {
        final b = page[(crun + 1) * 4 + j * 13];
        if (b == 0) {
          grp = Uint8List(0);
        } else {
          final off = b * 2;
          if (off >= 511) continue;
          final cb = page[off];
          int start;
          int len;
          if (cb == 0) {
            len = page[off + 1] * 2;
            start = off + 2;
          } else {
            len = cb * 2 - 1;
            start = off + 1;
          }
          if (len < 2 || start + len > 512) continue;
          // I primi due byte sono lo stile (istd).
          grp = Uint8List.sublistView(page, start + 2, start + len);
        }
      } else {
        final b = page[(crun + 1) * 4 + j];
        if (b == 0) {
          grp = Uint8List(0);
        } else {
          final off = b * 2;
          if (off >= 511) continue;
          final cb = page[off];
          if (off + 1 + cb > 512) continue;
          grp = Uint8List.sublistView(page, off + 1, off + 1 + cb);
        }
      }
      out.add((fcA, fcB, grp));
    }
  }
  return out;
}

WDoc? _parseDocStructured(Uint8List bytes, WordReport report) {
  final cfb = _Cfb(bytes);
  final word = cfb.stream('WordDocument');
  if (word == null || word.length < 0x200 || _u16(word, 0) != 0xA5EC) return null;
  final flags = _u16(word, 0x0A);
  if (flags & 0x0100 != 0) return null; // protetto da password
  if (_u16(word, 2) < 0xC1 || word.length < 0x1AA) return null;
  final table = cfb.stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
  if (table == null) return null;

  final ccp = _u32(word, 0x4C);
  final pieces = _docPieceList(table, _u32(word, 0x1A2), _u32(word, 0x1A6), ccp);
  if (pieces == null || ccp == 0 || ccp > 20000000) return null;

  // Testo, carattere per carattere.
  final text = List<int>.filled(ccp, 0x20);
  for (final p in pieces) {
    for (var cp = p.cpStart; cp < p.cpEnd; cp++) {
      final o = p.byteStart + (cp - p.cpStart) * p.bpc;
      if (p.bpc == 1) {
        if (o >= word.length) break;
        final b = word[o];
        text[cp] = b >= 0x80 && b < 0xA0 ? (_fromWinAnsi[b] ?? 0x20) : b;
      } else {
        if (o + 1 >= word.length) break;
        text[cp] = word[o] | word[o + 1] << 8;
      }
    }
  }

  // Formattazione dei caratteri.
  final cpProps = List<_Cp?>.filled(ccp, null);
  final chpx = _readFkps(word, table, _u32(word, 0x102 - 8), _u32(word, 0x106 - 8), false);
  for (final (fcA, fcB, grp) in chpx) {
    if (grp.isEmpty) continue;
    final c = _readCp(grp);
    for (final (a, b) in _fcToCp(pieces, fcA, fcB)) {
      for (var k = a; k < b && k < ccp; k++) {
        cpProps[k] = c;
      }
    }
  }

  // Formattazione dei paragrafi.
  final ppRuns = <(int, int, _Pp)>[];
  final papx = _readFkps(word, table, _u32(word, 0x102), _u32(word, 0x106), true);
  for (final (fcA, fcB, grp) in papx) {
    final pp = _readPp(grp);
    for (final (a, b) in _fcToCp(pieces, fcA, fcB)) {
      ppRuns.add((a, b, pp));
    }
  }
  ppRuns.sort((x, y) => x.$1.compareTo(y.$1));
  _Pp? ppAt(int cp) {
    var lo = 0;
    var hi = ppRuns.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      final r = ppRuns[mid];
      if (cp < r.$1) {
        hi = mid - 1;
      } else if (cp >= r.$2) {
        lo = mid + 1;
      } else {
        return r.$3;
      }
    }
    return null;
  }

  // Blocchi: paragrafi e tabelle.
  final blocks = <Object>[];
  final runs = <WRun>[];
  final buf = StringBuffer();
  _Cp? bufCp;
  var pageNext = false;
  var depth = 0;
  var inCode = false;
  var rowCells = <List<WPara>>[];
  var cellParas = <WPara>[];
  final rows = <_RowData>[];

  void flushRun() {
    if (buf.isEmpty) return;
    final c = bufCp;
    runs.add(WRun(
      buf.toString(),
      bold: c?.bold ?? false,
      italic: c?.italic ?? false,
      underline: c?.underline ?? false,
      strike: c?.strike ?? false,
      color: c?.ico != null && c!.ico! < _icoColors.length ? _icoColors[c.ico!] : 0,
      size: c?.size,
    ));
    buf.clear();
  }

  WPara makePara(_Pp? pp) {
    flushRun();
    final align = switch (pp?.jc) {
      1 => WAlign.center,
      2 => WAlign.right,
      3 || 4 => WAlign.justify,
      _ => WAlign.left,
    };
    final para = WPara(
      List<WRun>.of(runs),
      align: align,
      left: math.max(0.0, pp?.left ?? 0),
      right: math.max(0.0, pp?.right ?? 0),
      first: pp?.first ?? 0,
      before: pp?.before ?? 0,
      after: pp?.after ?? 0,
      lineMult: pp?.lineMult ?? 1.0,
      lineExact: pp?.lineExact,
      lineAtLeast: pp?.lineAtLeast ?? false,
      pageBreakBefore: pageNext,
    );
    pageNext = false;
    runs.clear();
    countWords(para.runs, report);
    report.paragraphs++;
    return para;
  }

  _RowData buildRow(_TDef? td) {
    var cells = rowCells;
    List<int> bounds;
    List<_Tc> tcs;
    if (td != null) {
      bounds = td.bounds;
      tcs = td.tcs;
      final itc = tcs.length;
      if (cells.length > itc) {
        final extra = [for (final c in cells.sublist(itc)) ...c];
        cells = [...cells.sublist(0, itc - 1), [...cells[itc - 1], ...extra]];
      }
      while (cells.length < itc) {
        cells.add([WPara(const [])]);
      }
    } else {
      final n = math.max(1, cells.length);
      bounds = [for (var i = 0; i <= n; i++) (9000 * i / n).round()];
      tcs = [for (var i = 0; i < n; i++) _Tc()..top = const WBorder(0.5, 0)
        ..left = const WBorder(0.5, 0)
        ..bottom = const WBorder(0.5, 0)
        ..right = const WBorder(0.5, 0)];
    }
    return _RowData(bounds, tcs, cells);
  }

  void flushTable() {
    if (rows.isEmpty) return;
    final all = <int>{};
    for (final r in rows) {
      for (final b in r.bounds) {
        all.add((b / 10).round() * 10);
      }
    }
    final grid = all.toList()..sort();
    if (grid.length < 2) {
      rows.clear();
      return;
    }
    int idx(int b) {
      final v = (b / 10).round() * 10;
      final i = grid.indexOf(v);
      return i < 0 ? 0 : i;
    }

    final wrows = <WRow>[];
    for (final r in rows) {
      final spans = <(int, int, _Tc, List<WPara>)>[];
      for (var i = 0; i < r.cells.length && i + 1 < r.bounds.length; i++) {
        final tc = i < r.tcs.length ? r.tcs[i] : _Tc();
        if (tc.merged && spans.isNotEmpty) {
          final prev = spans.removeLast();
          spans.add((prev.$1, idx(r.bounds[i + 1]), prev.$3, prev.$4));
        } else {
          spans.add((idx(r.bounds[i]), idx(r.bounds[i + 1]), tc, r.cells[i]));
        }
      }
      final cells = <WCell>[];
      for (final (a, b, tc, paras) in spans) {
        final cell = WCell(
          paras.isEmpty ? [WPara(const [])] : paras,
          span: math.max(1, b - a),
          vmerge: tc.vertRestart ? 1 : (tc.vertMerge ? 2 : 0),
          vAlign: tc.vAlign == 1 ? 1 : (tc.vAlign == 2 ? 2 : 0),
        );
        cell.top = tc.top;
        cell.left = tc.left;
        cell.bottom = tc.bottom;
        cell.right = tc.right;
        cells.add(cell);
      }
      wrows.add(WRow(cells));
    }
    final widths = [
      for (var i = 1; i < grid.length; i++) (grid[i] - grid[i - 1]) / 20,
    ];
    blocks.add(WTable(wrows, widths, indent: (grid.first / 20).clamp(-12.0, 200.0)));
    report.tables++;
    rows.clear();
  }

  for (var cp = 0; cp < ccp; cp++) {
    final ch = text[cp];
    if (ch == 0x13) {
      depth++;
      inCode = true;
      continue;
    }
    if (ch == 0x14) {
      if (depth > 0) inCode = false;
      continue;
    }
    if (ch == 0x15) {
      if (depth > 0) depth--;
      inCode = false;
      continue;
    }
    if (inCode) continue;
    if (ch == 0x0D || ch == 0x07) {
      final pp = ppAt(cp);
      final para = makePara(pp);
      if (pp != null && pp.inTable) {
        if (ch == 0x07 && pp.ttp) {
          rows.add(buildRow(pp.tdef));
          rowCells = <List<WPara>>[];
          cellParas = <WPara>[];
        } else {
          cellParas.add(para);
          if (ch == 0x07) {
            rowCells.add(cellParas);
            cellParas = <WPara>[];
          }
        }
      } else {
        flushTable();
        blocks.add(para);
      }
      continue;
    }
    if (ch == 0x0C) {
      flushRun();
      if (runs.isNotEmpty) {
        flushTable();
        blocks.add(makePara(null));
      }
      pageNext = true;
      continue;
    }
    if (ch == 0x01 || ch == 0x08 || ch == 0x1F || ch == 0x02 || ch == 0x05) continue;
    final cpObj = cpProps[cp];
    if (!identical(cpObj, bufCp)) {
      flushRun();
      bufCp = cpObj;
    }
    if (ch == 0x0B) {
      buf.write('\n');
    } else if (ch == 0x1E) {
      buf.write('-');
    } else if (ch < 0x20 && ch != 0x09) {
      continue;
    } else {
      buf.writeCharCode(ch);
    }
  }
  flushRun();
  if (runs.isNotEmpty) {
    flushTable();
    blocks.add(makePara(null));
  }
  flushTable();

  final hasContent = blocks.any((b) =>
      (b is WPara && b.runs.isNotEmpty) || b is WTable);
  if (!hasContent) return null;
  return WDoc(blocks, defaultSize: 10);
}
