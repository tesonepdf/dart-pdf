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
  final out = <_Para>[];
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


/// Legge un `.doc` (testo dei paragrafi).
WDoc parseDoc(Uint8List bytes, WordReport report) {
  final paras = _docParagraphs(bytes);
  for (final p in paras) {
    countWords(p.runs, report);
  }
  report.paragraphs = paras.length;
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
