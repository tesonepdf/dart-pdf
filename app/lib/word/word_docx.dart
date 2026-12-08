import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'word_model.dart';
import 'word_xml.dart';

/// Lettura di un `.docx`: stili, numerazioni, paragrafi, tabelle, immagini,
/// caselle di testo, intestazioni e piedi di pagina.

const _pageMark = '\uE002';
const pageToken = '\uE000PAGE\uE001';
const pagesToken = '\uE000NUMPAGES\uE001';

/// Proprieta' di paragrafo e di testo, tutte facoltative: servono a unire
/// valori predefiniti, stile e formattazione diretta.
class _P {
  bool? bold, italic, underline, strike, caps, keepNext, pageBreakBefore;
  double? size, before, after, left, right, first, lineMult, lineExact;
  bool lineAtLeast = false;
  int? color, shade, numId, ilvl;
  WFamily? family;
  WAlign? align;
  List<double>? tabs;

  _P merge(_P o) {
    final r = _P();
    r.bold = o.bold ?? bold;
    r.italic = o.italic ?? italic;
    r.underline = o.underline ?? underline;
    r.strike = o.strike ?? strike;
    r.caps = o.caps ?? caps;
    r.keepNext = o.keepNext ?? keepNext;
    r.pageBreakBefore = o.pageBreakBefore ?? pageBreakBefore;
    r.size = o.size ?? size;
    r.before = o.before ?? before;
    r.after = o.after ?? after;
    r.left = o.left ?? left;
    r.right = o.right ?? right;
    r.first = o.first ?? first;
    if (o.lineMult != null || o.lineExact != null) {
      r.lineMult = o.lineMult;
      r.lineExact = o.lineExact;
      r.lineAtLeast = o.lineAtLeast;
    } else {
      r.lineMult = lineMult;
      r.lineExact = lineExact;
      r.lineAtLeast = lineAtLeast;
    }
    r.color = o.color ?? color;
    r.shade = o.shade ?? shade;
    r.numId = o.numId ?? numId;
    r.ilvl = o.ilvl ?? ilvl;
    r.family = o.family ?? family;
    r.align = o.align ?? align;
    r.tabs = o.tabs ?? tabs;
    return r;
  }
}

bool _flag(WXml e) {
  final v = e.attr('val');
  return v == null || !(v == '0' || v == 'false' || v == 'off');
}

double? _tw(String? v) {
  final n = double.tryParse(v ?? '');
  return n == null ? null : n / 20;
}

WFamily _familyOf(String name) {
  final n = name.toLowerCase();
  const serif = [
    'times', 'serif', 'georgia', 'garamond', 'cambria', 'palatino', //
    'book', 'century', 'minion', 'baskerville',
  ];
  const mono = ['courier', 'consolas', 'mono', 'lucida console', 'menlo'];
  for (final k in mono) {
    if (n.contains(k)) return WFamily.mono;
  }
  for (final k in serif) {
    if (n.contains(k) && !n.contains('sans')) return WFamily.serif;
  }
  return WFamily.sans;
}

int? _hex(String? v) {
  if (v == null || !RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(v)) return null;
  return int.parse(v, radix: 16);
}

void _readRPr(WXml? r, _P p) {
  if (r == null) return;
  for (final e in r.elements) {
    switch (e.local) {
      case 'b': {
        p.bold = _flag(e);
      }
      case 'i': {
        p.italic = _flag(e);
      }
      case 'u': {
        final v = e.attr('val');
        p.underline = v != null && v != 'none';
      }
      case 'strike':
      case 'dstrike': {
        p.strike = _flag(e);
      }
      case 'caps':
      case 'smallCaps': {
        p.caps = _flag(e);
      }
      case 'color': {
        final c = _hex(e.attr('val'));
        if (c != null) p.color = c;
      }
      case 'sz': {
        final v = double.tryParse(e.attr('val') ?? '');
        if (v != null) p.size = v / 2;
      }
      case 'rFonts': {
        final f = e.attr('ascii') ?? e.attr('hAnsi') ?? e.attr('cs');
        if (f != null) p.family = _familyOf(f);
      }
    }
  }
}

void _readPPr(WXml? pp, _P p) {
  if (pp == null) return;
  for (final e in pp.elements) {
    switch (e.local) {
      case 'jc': {
        p.align = switch (e.attr('val')) {
          'center' => WAlign.center,
          'right' || 'end' => WAlign.right,
          'both' || 'distribute' => WAlign.justify,
          _ => WAlign.left,
        };
      }
      case 'spacing': {
        final b = _tw(e.attr('before'));
        if (b != null) p.before = b;
        final a = _tw(e.attr('after'));
        if (a != null) p.after = a;
        final l = double.tryParse(e.attr('line') ?? '');
        if (l != null) {
          final rule = e.attr('lineRule');
          if (rule == 'exact' || rule == 'atLeast') {
            p.lineExact = l / 20;
            p.lineAtLeast = rule == 'atLeast';
            p.lineMult = null;
          } else {
            p.lineMult = l / 240;
            p.lineExact = null;
            p.lineAtLeast = false;
          }
        }
      }
      case 'ind': {
        final l = _tw(e.attr('left') ?? e.attr('start'));
        if (l != null) p.left = l;
        final r = _tw(e.attr('right') ?? e.attr('end'));
        if (r != null) p.right = r;
        final f = _tw(e.attr('firstLine'));
        if (f != null) p.first = f;
        final h = _tw(e.attr('hanging'));
        if (h != null) p.first = -h;
      }
      case 'numPr': {
        final n = int.tryParse(e.child('numId')?.attr('val') ?? '');
        if (n != null) p.numId = n;
        final l = int.tryParse(e.child('ilvl')?.attr('val') ?? '');
        if (l != null) p.ilvl = l;
      }
      case 'keepNext': {
        p.keepNext = _flag(e);
      }
      case 'pageBreakBefore': {
        p.pageBreakBefore = _flag(e);
      }
      case 'shd': {
        final c = _hex(e.attr('fill'));
        if (c != null) p.shade = c;
      }
      case 'tabs': {
        final list = <double>[];
        for (final t in e.children('tab')) {
          final pos = _tw(t.attr('pos'));
          if (t.attr('val') != 'clear' && pos != null) list.add(pos);
        }
        p.tabs = list;
      }
    }
  }
}

/// Stili: predefiniti del documento e stili con nome (anche a catena).
class _Styles {
  _Styles(WXml? root) {
    if (root == null) return;
    final dd = root.child('docDefaults');
    _readRPr(dd?.child('rPrDefault')?.child('rPr'), docDefault);
    _readPPr(dd?.child('pPrDefault')?.child('pPr'), docDefault);
    for (final st in root.children('style')) {
      final id = st.attr('styleId');
      if (id == null) continue;
      _byId[id] = st;
      if (st.attr('default') == '1') {
        final type = st.attr('type');
        if (type == 'paragraph') defaultPara = id;
        if (type == 'table') defaultTable = id;
      }
    }
  }

  final Map<String, WXml> _byId = {};
  final Map<String, _P> _cache = {};
  final Map<String, Map<String, WBorder?>> _tableCache = {};
  final _P docDefault = _P();
  String? defaultPara;
  String? defaultTable;

  _P resolve(String? id, [int depth = 0]) {
    id ??= defaultPara;
    if (id == null || depth > 12) return _P();
    final cached = _cache[id];
    if (cached != null) return cached;
    final st = _byId[id];
    if (st == null) return _P();
    final base = st.child('basedOn')?.attr('val');
    final inherited = base != null ? resolve(base, depth + 1) : _P();
    final own = _P();
    _readPPr(st.child('pPr'), own);
    _readRPr(st.child('rPr'), own);
    return _cache[id] = inherited.merge(own);
  }

  /// Bordi di una tabella dallo stile (e dagli stili da cui deriva).
  Map<String, WBorder?> tableBorders(String? id, [int depth = 0]) {
    id ??= defaultTable;
    if (id == null || depth > 12) return {};
    final cached = _tableCache[id];
    if (cached != null) return cached;
    final st = _byId[id];
    if (st == null) return {};
    final base = st.child('basedOn')?.attr('val');
    final map = <String, WBorder?>{
      if (base != null) ...tableBorders(base, depth + 1),
    };
    readBorders(st.child('tblPr')?.child('tblBorders'), map);
    return _tableCache[id] = map;
  }
}

WBorder? _border(WXml e) {
  final v = e.attr('val');
  if (v == null || v == 'nil' || v == 'none') return null;
  final sz = double.tryParse(e.attr('sz') ?? '') ?? 4;
  return WBorder((sz / 8).clamp(0.25, 6.0), _hex(e.attr('color')) ?? 0);
}

/// Legge i lati di un blocco di bordi (top, left, bottom, right, insideH,
/// insideV). Un lato presente con valore "nil" resta come null = nessun bordo.
void readBorders(WXml? b, Map<String, WBorder?> out) {
  if (b == null) return;
  for (final e in b.elements) {
    final side = switch (e.local) {
      'top' => 'top',
      'left' || 'start' => 'left',
      'bottom' => 'bottom',
      'right' || 'end' => 'right',
      'insideH' => 'insideH',
      'insideV' => 'insideV',
      _ => null,
    };
    if (side != null) out[side] = _border(e);
  }
}

class _Lvl {
  _Lvl(this.fmt, this.text, this.start, this.left, this.hanging);
  final String fmt;
  final String text;
  final int start;
  final double? left;
  final double? hanging;
}

String _letters(int n, bool upper) {
  var s = '';
  var v = n;
  while (v > 0) {
    v--;
    s = String.fromCharCode(97 + v % 26) + s;
    v ~/= 26;
  }
  return upper ? s.toUpperCase() : s;
}

String _roman(int n, bool upper) {
  const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const syms = [
    'm', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i', //
  ];
  var v = n;
  final b = StringBuffer();
  for (var i = 0; i < vals.length; i++) {
    while (v >= vals[i]) {
      b.write(syms[i]);
      v -= vals[i];
    }
  }
  return upper ? b.toString().toUpperCase() : b.toString();
}

String _formatNumber(String fmt, int n) => switch (fmt) {
      'lowerLetter' => _letters(n, false),
      'upperLetter' => _letters(n, true),
      'lowerRoman' => _roman(n, false),
      'upperRoman' => _roman(n, true),
      'decimalZero' => n < 10 ? '0$n' : '$n',
      _ => '$n',
    };

class _Numbering {
  _Numbering(WXml? root) {
    if (root == null) return;
    for (final an in root.children('abstractNum')) {
      final id = int.tryParse(an.attr('abstractNumId') ?? '');
      if (id == null) continue;
      final levels = <int, _Lvl>{};
      for (final lvl in an.children('lvl')) {
        final il = int.tryParse(lvl.attr('ilvl') ?? '');
        if (il == null) continue;
        final ind = lvl.child('pPr')?.child('ind');
        levels[il] = _Lvl(
          lvl.child('numFmt')?.attr('val') ?? 'decimal',
          lvl.child('lvlText')?.attr('val') ?? '',
          int.tryParse(lvl.child('start')?.attr('val') ?? '') ?? 1,
          _tw(ind?.attr('left') ?? ind?.attr('start')),
          _tw(ind?.attr('hanging')),
        );
      }
      _abs[id] = levels;
    }
    for (final n in root.children('num')) {
      final id = int.tryParse(n.attr('numId') ?? '');
      final a = int.tryParse(n.child('abstractNumId')?.attr('val') ?? '');
      if (id != null && a != null) _numToAbs[id] = a;
    }
  }

  final Map<int, Map<int, _Lvl>> _abs = {};
  final Map<int, int> _numToAbs = {};
  final Map<int, List<int>> _counters = {};

  _Lvl? level(int numId, int ilvl) => _abs[_numToAbs[numId]]?[ilvl];

  /// Segno del paragrafo successivo di questo elenco ("•", "3.", "b)").
  String marker(int numId, int ilvl) {
    final lvl = level(numId, ilvl);
    if (lvl == null) return '\u2022';
    final c = _counters.putIfAbsent(numId, () => List.filled(9, 0));
    if (ilvl < 0 || ilvl > 8) return '\u2022';
    c[ilvl] = c[ilvl] == 0 ? lvl.start : c[ilvl] + 1;
    for (var j = ilvl + 1; j < 9; j++) {
      c[j] = 0;
    }
    if (lvl.fmt == 'bullet') return _bullet(lvl.text);
    if (lvl.fmt == 'none') return '';
    return lvl.text.replaceAllMapped(RegExp(r'%([1-9])'), (m) {
      final k = int.parse(m[1]!) - 1;
      final l = level(numId, k);
      var v = c[k];
      if (v == 0) v = l?.start ?? 1;
      return _formatNumber(l?.fmt ?? 'decimal', v);
    });
  }

  String _bullet(String t) {
    if (t.isEmpty) return '\u2022';
    final code = t.runes.first;
    if (code >= 0xF000 && code <= 0xF0FF) {
      return switch (code) {
        0xF0D8 => '>',
        0xF0FC => 'v',
        0xF0A7 || 0xF06E || 0xF0A8 => '\u2022',
        _ => '\u2022',
      };
    }
    if (t == 'o') return 'o';
    return t;
  }
}

class _Ctx {
  _Ctx(this.archive, this.styles, this.numbering, this.rels, this.report);

  final Archive archive;
  final _Styles styles;
  final _Numbering numbering;
  Map<String, String> rels;
  final WordReport report;
  bool pageBreakNext = false;

  Uint8List? media(String id) {
    final target = rels[id];
    if (target == null) return null;
    final parts = <String>['word'];
    for (final p in target.split('/')) {
      if (p == '..') {
        if (parts.length > 1) parts.removeLast();
      } else if (p.isNotEmpty && p != '.') {
        parts.add(p);
      }
    }
    final f = archive.findFile(parts.join('/'));
    if (f == null) return null;
    return Uint8List.fromList(f.content as List<int>);
  }
}

String? _read(Archive a, String path) {
  final f = a.findFile(path);
  if (f == null) return null;
  return utf8.decode(f.content as List<int>, allowMalformed: true);
}

Map<String, String> _relsOf(Archive a, String path) {
  final xml = _read(a, path);
  final out = <String, String>{};
  if (xml == null) return out;
  for (final r in parseXml(xml).children('Relationship')) {
    final id = r.attr('Id');
    final t = r.attr('Target');
    if (id != null && t != null) out[id] = t;
  }
  return out;
}

class _State {
  final List<WRun> runs = [];
  final List<WImage> images = [];
  final List<Object> extra = [];
  int fieldDepth = 0;
  bool inInstr = false;
  bool skip = false;
  final StringBuffer instr = StringBuffer();
}

double? _cssLength(String? style, String prop) {
  if (style == null) return null;
  final m = RegExp('$prop\\s*:\\s*([\\d.]+)\\s*(pt|in|cm|mm|px)?')
      .firstMatch(style);
  if (m == null) return null;
  final v = double.tryParse(m[1]!);
  if (v == null) return null;
  return switch (m[2]) {
    'in' => v * 72,
    'cm' => v * 72 / 2.54,
    'mm' => v * 72 / 25.4,
    'px' => v * 0.75,
    _ => v,
  };
}

String _symbolChar(String? hex) {
  final code = int.tryParse(hex ?? '', radix: 16);
  if (code == null) return '';
  return switch (code) {
    0xF0B7 || 0xF0A7 || 0xF06E => '\u2022',
    0xF0D8 => '>',
    0xF0FC => 'v',
    _ => code >= 0xF000 ? '\u2022' : String.fromCharCode(code),
  };
}

void _run(WXml r, _P base, _State st, _Ctx c) {
  final rp = _P();
  final rPr = r.child('rPr');
  _readRPr(rPr, rp);
  var eff = base;
  final rs = rPr?.child('rStyle')?.attr('val');
  if (rs != null) {
    final cs = c.styles.resolve(rs);
    final onlyRun = _P()
      ..bold = cs.bold
      ..italic = cs.italic
      ..underline = cs.underline
      ..strike = cs.strike
      ..caps = cs.caps
      ..size = cs.size
      ..color = cs.color
      ..family = cs.family;
    eff = eff.merge(onlyRun);
  }
  eff = eff.merge(rp);

  final text = StringBuffer();
  void flush() {
    if (text.isEmpty) return;
    var t = text.toString();
    if (eff.caps == true) t = t.toUpperCase();
    st.runs.add(WRun(
      t,
      bold: eff.bold ?? false,
      italic: eff.italic ?? false,
      underline: eff.underline ?? false,
      strike: eff.strike ?? false,
      color: eff.color ?? 0,
      size: eff.size,
      family: eff.family,
    ));
    text.clear();
  }

  void handle(WXml e) {
    switch (e.local) {
      case 't': {
        if (!st.skip && !st.inInstr) text.write(e.text);
      }
      case 'tab': {
        if (!st.skip && !st.inInstr) text.write('\t');
      }
      case 'br': {
        if (e.attr('type') == 'page') {
          flush();
          st.runs.add(const WRun(_pageMark));
        } else if (!st.skip && !st.inInstr) {
          text.write('\n');
        }
      }
      case 'cr': {
        if (!st.skip && !st.inInstr) text.write('\n');
      }
      case 'noBreakHyphen': {
        text.write('-');
      }
      case 'sym': {
        text.write(_symbolChar(e.attr('char')));
      }
      case 'instrText': {
        if (st.inInstr) st.instr.write(e.text);
      }
      case 'fldChar': {
        switch (e.attr('fldCharType')) {
          case 'begin':
            st.fieldDepth++;
            if (st.fieldDepth == 1) {
              st.inInstr = true;
              st.skip = false;
              st.instr.clear();
            }
          case 'separate':
            if (st.fieldDepth == 1) {
              st.inInstr = false;
              final code = st.instr.toString().toUpperCase();
              if (code.contains('NUMPAGES')) {
                flush();
                st.runs.add(WRun(pagesToken,
                    bold: eff.bold ?? false, size: eff.size, family: eff.family));
                st.skip = true;
              } else if (RegExp(r'\bPAGE\b').hasMatch(code)) {
                flush();
                st.runs.add(WRun(pageToken,
                    bold: eff.bold ?? false, size: eff.size, family: eff.family));
                st.skip = true;
              }
            }
          case 'end':
            st.fieldDepth = st.fieldDepth > 0 ? st.fieldDepth - 1 : 0;
            if (st.fieldDepth == 0) {
              st.skip = false;
              st.inInstr = false;
            }
        }
      }
      case 'drawing': {
        _drawing(e, st, c);
      }
      case 'pict': {
        _pict(e, st, c);
      }
      case 'AlternateContent': {
        final choice = e.child('Choice') ?? e.child('Fallback');
        if (choice != null) {
          for (final inner in choice.elements) {
            handle(inner);
          }
        }
      }
    }
  }

  for (final e in r.elements) {
    handle(e);
  }
  flush();
}

void _drawing(WXml d, _State st, _Ctx c) {
  final box = d.child('anchor') ?? d.child('inline');
  if (box == null) return;
  final extent = box.child('extent');
  final w = (double.tryParse(extent?.attr('cx') ?? '') ?? 0) / 12700;
  final h = (double.tryParse(extent?.attr('cy') ?? '') ?? 0) / 12700;
  final blip = box.descendants('blip').firstOrNull;
  final embed = blip?.attr('embed');
  if (blip != null && embed != null) {
    c.report.images++;
    final bytes = c.media(embed);
    final floating = d.child('anchor') != null;
    if (floating) c.report.floating++;
    if (bytes != null && w > 0 && h > 0) {
      st.images.add(WImage(bytes, w, h, floating: floating));
    } else {
      c.report.imagesSkipped++;
    }
  }
  for (final tx in box.descendants('txbxContent')) {
    c.report.floating++;
    st.extra.addAll(_blocks(tx, c));
  }
}

void _pict(WXml p, _State st, _Ctx c) {
  final img = p.descendants('imagedata').firstOrNull;
  final id = img?.attr('id');
  if (img != null && id != null) {
    c.report.images++;
    final shape = p.descendants('shape').firstOrNull;
    final style = shape?.attr('style');
    final w = _cssLength(style, 'width');
    final h = _cssLength(style, 'height');
    final bytes = c.media(id);
    if (bytes != null && w != null && h != null) {
      st.images.add(WImage(bytes, w, h));
    } else {
      c.report.imagesSkipped++;
    }
  }
  for (final tx in p.descendants('txbxContent')) {
    c.report.floating++;
    st.extra.addAll(_blocks(tx, c));
  }
}

void _inline(WXml node, _P base, _State st, _Ctx c) {
  switch (node.local) {
    case 'r': {
      _run(node, base, st, c);
    }
    case 'hyperlink':
    case 'ins':
    case 'smartTag':
    case 'customXml':
    case 'sdtContent': {
      for (final e in node.elements) {
        _inline(e, base, st, c);
      }
    }
    case 'sdt': {
      final content = node.child('sdtContent');
      if (content != null) _inline(content, base, st, c);
    }
    case 'fldSimple': {
      final code = (node.attr('instr') ?? '').toUpperCase();
      if (code.contains('NUMPAGES')) {
        st.runs.add(const WRun(pagesToken));
      } else if (RegExp(r'\bPAGE\b').hasMatch(code)) {
        st.runs.add(const WRun(pageToken));
      } else {
        for (final e in node.elements) {
          _inline(e, base, st, c);
        }
      }
    }
    case 'AlternateContent': {
      final choice = node.child('Choice') ?? node.child('Fallback');
      if (choice != null) {
        for (final e in choice.elements) {
          _inline(e, base, st, c);
        }
      }
    }
  }
}

/// Aggiunge al rapporto le parole di [runs] (senza segnaposto di pagina).
void countWords(Iterable<WRun> runs, WordReport report) {
  for (final r in runs) {
    if (r.text == _pageMark) continue;
    final t = r.text.replaceAll(pageToken, '').replaceAll(pagesToken, '');
    for (final m in RegExp(r'\S+').allMatches(t)) {
      final w = normalizeWord(m[0]!);
      if (w.isNotEmpty) {
        report.words++;
        for (final u in w.codeUnits) {
          report.chars++;
          report.sourceChars[u] = (report.sourceChars[u] ?? 0) + 1;
        }
      }
    }
  }
}

/// Solo lettere e cifre, minuscole: per confrontare le parole del file con
/// quelle lette dal PDF senza dipendere da punteggiatura e maiuscole.
String normalizeWord(String w) =>
    w.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

List<Object> _paragraph(WXml p, _Ctx c, {bool count = true}) {
  final ppr = p.child('pPr');
  final styleId = ppr?.child('pStyle')?.attr('val');
  final direct = _P();
  _readPPr(ppr, direct);
  var eff = c.styles.docDefault.merge(c.styles.resolve(styleId)).merge(direct);

  // Segno dell'elenco puntato o numerato.
  String? marker;
  var left = eff.left ?? 0;
  var first = eff.first ?? 0;
  final numId = eff.numId;
  if (numId != null && numId != 0) {
    final il = eff.ilvl ?? 0;
    final m = c.numbering.marker(numId, il);
    if (m.isNotEmpty) marker = m;
    final lvl = c.numbering.level(numId, il);
    if (lvl != null && direct.left == null && lvl.left != null) {
      left = lvl.left!;
      first = lvl.hanging != null ? -lvl.hanging! : 0;
    }
  }

  final st = _State();
  for (final e in p.elements) {
    _inline(e, eff, st, c);
  }

  // Un'interruzione di pagina dentro il paragrafo lo divide in due.
  final parts = <List<WRun>>[[]];
  for (final r in st.runs) {
    if (r.text == _pageMark) {
      parts.add([]);
    } else {
      parts.last.add(r);
    }
  }

  final markSize = () {
    final mp = _P();
    _readRPr(ppr?.child('rPr'), mp);
    return mp.size ?? eff.size;
  }();

  WRun? markerRun;
  if (marker != null) {
    final firstRun = st.runs.where((r) => r.text != _pageMark).firstOrNull;
    markerRun = WRun(
      marker,
      bold: firstRun?.bold ?? false,
      size: firstRun?.size ?? eff.size,
      family: firstRun?.family ?? eff.family,
      color: firstRun?.color ?? 0,
    );
  }

  final out = <Object>[];
  final forced = c.pageBreakNext || eff.pageBreakBefore == true;
  c.pageBreakNext = false;
  for (var i = 0; i < parts.length; i++) {
    final runs = parts[i];
    final last = i == parts.length - 1;
    if (runs.isEmpty && last && i > 0 && st.images.isEmpty) {
      // L'interruzione era in fondo: la pagina nuova la apre il blocco dopo.
      c.pageBreakNext = true;
      continue;
    }
    out.add(WPara(
      runs,
      images: i == 0 ? st.images : const [],
      align: eff.align ?? WAlign.left,
      left: left,
      right: eff.right ?? 0,
      first: first,
      before: eff.before ?? 0,
      after: eff.after ?? 0,
      lineMult: eff.lineMult ?? 1.0,
      lineExact: eff.lineExact,
      lineAtLeast: eff.lineAtLeast,
      marker: i == 0 ? marker : null,
      markerRun: i == 0 ? markerRun : null,
      pageBreakBefore: i > 0 || (i == 0 && forced),
      keepNext: eff.keepNext ?? false,
      tabs: eff.tabs ?? const [],
      shade: eff.shade,
      emptySize: markSize,
    ));
  }
  // Fine sezione ("pagina successiva"): il blocco dopo comincia su una pagina nuova.
  final sect = ppr?.child('sectPr');
  if (sect != null && sect.child('type')?.attr('val') != 'continuous') {
    c.pageBreakNext = true;
  }
  if (count) {
    c.report.paragraphs++;
    for (final o in out) {
      if (o is WPara) countWords(o.runs, c.report);
    }
  }
  out.addAll(st.extra);
  return out;
}

WTable? _table(WXml t, _Ctx c) {
  c.report.tables++;
  final pr = t.child('tblPr');
  final styleId = pr?.child('tblStyle')?.attr('val');
  final borders = <String, WBorder?>{...c.styles.tableBorders(styleId)};
  readBorders(pr?.child('tblBorders'), borders);
  final mar = pr?.child('tblCellMar');
  double padOf(String side, double def) {
    final v = _tw(mar?.child(side)?.attr('w'));
    return v ?? def;
  }

  final padL = padOf('left', padOf('start', 5.4));
  final padR = padOf('right', padOf('end', 5.4));
  final padT = padOf('top', 0);
  final padB = padOf('bottom', 0);
  final indent = _tw(pr?.child('tblInd')?.attr('w')) ?? 0;

  final grid = <double>[
    for (final g in t.child('tblGrid')?.children('gridCol') ?? const <WXml>[])
      (double.tryParse(g.attr('w') ?? '') ?? 0) / 20,
  ];

  final rows = <WRow>[];
  for (final tr in t.children('tr')) {
    final trPr = tr.child('trPr');
    final trH = trPr?.child('trHeight');
    final height = _tw(trH?.attr('val'));
    final exact = trH?.attr('hRule') == 'exact';
    final cells = <WCell>[];
    for (final tc in tr.children('tc')) {
      final tcPr = tc.child('tcPr');
      final span = int.tryParse(tcPr?.child('gridSpan')?.attr('val') ?? '') ?? 1;
      final vm = tcPr?.child('vMerge');
      final vmerge = vm == null ? 0 : (vm.attr('val') == 'restart' ? 1 : 2);
      final tcW = tcPr?.child('tcW');
      final width =
          tcW?.attr('type') == 'pct' ? null : _tw(tcW?.attr('w'));
      final shade = _hex(tcPr?.child('shd')?.attr('fill'));
      final own = <String, WBorder?>{};
      readBorders(tcPr?.child('tcBorders'), own);
      final va = tcPr?.child('vAlign')?.attr('val');
      final blocks = _blocks(tc, c);
      if (blocks.isEmpty) blocks.add(WPara(const []));
      final cell = WCell(
        blocks,
        span: span < 1 ? 1 : span,
        vmerge: vmerge,
        shade: shade,
        width: width,
        padLeft: padL,
        padRight: padR,
        padTop: padT,
        padBottom: padB,
        vAlign: va == 'center' ? 1 : (va == 'bottom' ? 2 : 0),
      );
      // I lati propri della cella battono quelli della tabella: li tengo da
      // parte e li risolvo dopo, quando si sa dove sta la cella.
      cell.top = own.containsKey('top') ? own['top'] : _unset;
      cell.left = own.containsKey('left') ? own['left'] : _unset;
      cell.bottom = own.containsKey('bottom') ? own['bottom'] : _unset;
      cell.right = own.containsKey('right') ? own['right'] : _unset;
      cells.add(cell);
    }
    rows.add(WRow(cells, height: height, exact: exact));
  }
  if (rows.isEmpty) return null;

  // Griglia: da tblGrid, altrimenti dalla riga con piu' colonne.
  var cols = grid;
  if (cols.isEmpty) {
    List<double> best = const [];
    for (final r in rows) {
      final w = <double>[];
      for (final cell in r.cells) {
        final each = (cell.width ?? 0) / cell.span;
        for (var k = 0; k < cell.span; k++) {
          w.add(each);
        }
      }
      if (w.length > best.length) best = w;
    }
    cols = best;
  }
  var ncols = cols.length;
  for (final r in rows) {
    final n = r.cells.fold<int>(0, (a, b) => a + b.span);
    if (n > ncols) ncols = n;
  }

  for (var ri = 0; ri < rows.length; ri++) {
    var colStart = 0;
    for (final cell in rows[ri].cells) {
      final colEnd = colStart + cell.span;
      cell.top = identical(cell.top, _unset)
          ? (ri == 0 ? borders['top'] : borders['insideH'])
          : cell.top;
      cell.bottom = identical(cell.bottom, _unset)
          ? (ri == rows.length - 1 ? borders['bottom'] : borders['insideH'])
          : cell.bottom;
      cell.left = identical(cell.left, _unset)
          ? (colStart == 0 ? borders['left'] : borders['insideV'])
          : cell.left;
      cell.right = identical(cell.right, _unset)
          ? (colEnd >= ncols ? borders['right'] : borders['insideV'])
          : cell.right;
      colStart = colEnd;
    }
  }
  return WTable(rows, cols, indent: indent);
}

/// Segnaposto: "questo lato non e' stato indicato dalla cella".
const WBorder _unset = WBorder(-1, 0);

List<Object> _blocks(WXml parent, _Ctx c) {
  final out = <Object>[];
  for (final e in parent.elements) {
    switch (e.local) {
      case 'p': {
        out.addAll(_paragraph(e, c));
      }
      case 'tbl': {
        final t = _table(e, c);
        if (t != null) out.add(t);
      }
      case 'sdt': {
        final content = e.child('sdtContent');
        if (content != null) out.addAll(_blocks(content, c));
      }
      case 'sdtContent':
      case 'customXml':
      case 'ins': {
        out.addAll(_blocks(e, c));
      }
    }
  }
  return out;
}

WSection _section(WXml? sp) {
  if (sp == null) return const WSection();
  final sz = sp.child('pgSz');
  final mar = sp.child('pgMar');
  var w = _tw(sz?.attr('w')) ?? 595.3;
  var h = _tw(sz?.attr('h')) ?? 841.9;
  if (sz?.attr('orient') == 'landscape' && w < h) {
    final t = w;
    w = h;
    h = t;
  }
  return WSection(
    width: w,
    height: h,
    top: _tw(mar?.attr('top')) ?? 56.7,
    bottom: _tw(mar?.attr('bottom')) ?? 56.7,
    left: _tw(mar?.attr('left')) ?? 56.7,
    right: _tw(mar?.attr('right')) ?? 56.7,
    header: _tw(mar?.attr('header')) ?? 35.4,
    footer: _tw(mar?.attr('footer')) ?? 35.4,
  );
}

/// Legge un `.docx`. Lancia [FormatException] se non e' leggibile.
WDoc parseDocx(Uint8List bytes, WordReport report) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('file .docx non valido');
  }
  final docXml = _read(archive, 'word/document.xml');
  if (docXml == null) throw const FormatException('file .docx senza testo');
  final stylesXml = _read(archive, 'word/styles.xml');
  final styles = _Styles(stylesXml == null ? null : parseXml(stylesXml));
  final numXml = _read(archive, 'word/numbering.xml');
  final numbering = _Numbering(numXml == null ? null : parseXml(numXml));
  final rels = _relsOf(archive, 'word/_rels/document.xml.rels');
  final c = _Ctx(archive, styles, numbering, rels, report);

  final root = parseXml(docXml);
  final body = root.child('body') ?? root;
  final blocks = _blocks(body, c);
  final sect = body.child('sectPr');
  final section = _section(sect);

  // Intestazione e piede di pagina predefiniti (non contano nel rapporto).
  List<Object> part(String kind) {
    final ref = sect?.children('${kind}Reference').firstWhere(
          (e) => (e.attr('type') ?? 'default') == 'default',
          orElse: () => WXml('none', const {}),
        );
    final id = ref?.attr('id');
    final target = id == null ? null : rels[id];
    if (target == null) return const [];
    final xml = _read(archive, 'word/$target');
    if (xml == null) return const [];
    final saved = WordReport();
    final hc = _Ctx(archive, styles, numbering, rels, saved);
    return _blocks(parseXml(xml), hc);
  }

  final hasContent = blocks.any((b) =>
      (b is WPara && (b.runs.isNotEmpty || b.images.isNotEmpty)) ||
      b is WTable);
  if (!hasContent) throw const FormatException('il documento non contiene testo');
  return WDoc(
    blocks,
    section: section,
    header: part('header'),
    footer: part('footer'),
    defaultSize: styles.docDefault.size ?? 11,
    defaultFamily: styles.docDefault.family ?? WFamily.sans,
  );
}
