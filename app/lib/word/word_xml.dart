/// Piccolo lettore XML per i file Word (document.xml, styles.xml...): legge
/// elementi, attributi e testo. I nomi con prefisso (`w:p`) si cercano anche
/// per nome locale (`p`).
class WXml {
  WXml(this.name, this.attrs);

  final String name;
  final Map<String, String> attrs;
  final List<WXml> elements = [];
  final StringBuffer _text = StringBuffer();

  String get local {
    final i = name.indexOf(':');
    return i < 0 ? name : name.substring(i + 1);
  }

  /// Valore di un attributo, cercato per nome locale (`val` trova `w:val`).
  String? attr(String localName) {
    final direct = attrs[localName];
    if (direct != null) return direct;
    for (final e in attrs.entries) {
      if (e.key.endsWith(':$localName')) return e.value;
    }
    return null;
  }

  String get text => _text.toString();

  WXml? child(String localName) {
    for (final e in elements) {
      if (e.local == localName) return e;
    }
    return null;
  }

  Iterable<WXml> children(String localName) =>
      elements.where((e) => e.local == localName);

  /// Tutti i discendenti con quel nome locale, in ordine di documento.
  Iterable<WXml> descendants(String localName) sync* {
    for (final e in elements) {
      if (e.local == localName) yield e;
      yield* e.descendants(localName);
    }
  }
}

final RegExp _attrRe =
    RegExp(r'''([\w:.\-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');

String _decode(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(
    RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);'),
    (m) {
      final e = m[1]!;
      switch (e) {
        case 'amp':
          return '&';
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
      }
      final code = e.startsWith('#x')
          ? int.tryParse(e.substring(2), radix: 16)
          : int.tryParse(e.substring(1));
      return code == null || code <= 0 || code > 0x10FFFF
          ? ''
          : String.fromCharCode(code);
    },
  );
}

/// Fine di un tag: il `>` che non sta dentro le virgolette di un attributo.
int _tagEnd(String s, int from) {
  String? quote;
  for (var i = from; i < s.length; i++) {
    final c = s[i];
    if (quote != null) {
      if (c == quote) quote = null;
    } else if (c == '"' || c == "'") {
      quote = c;
    } else if (c == '>') {
      return i;
    }
  }
  return -1;
}

/// Legge [xml] e restituisce l'elemento radice.
WXml parseXml(String xml) {
  final root = WXml('#root', const {});
  final stack = <WXml>[root];
  var i = 0;
  final n = xml.length;
  while (i < n) {
    final lt = xml.indexOf('<', i);
    if (lt < 0) {
      stack.last._text.write(_decode(xml.substring(i)));
      break;
    }
    if (lt > i) stack.last._text.write(_decode(xml.substring(i, lt)));
    if (xml.startsWith('<!--', lt)) {
      final e = xml.indexOf('-->', lt + 4);
      i = e < 0 ? n : e + 3;
      continue;
    }
    if (xml.startsWith('<![CDATA[', lt)) {
      final e = xml.indexOf(']]>', lt + 9);
      stack.last._text.write(xml.substring(lt + 9, e < 0 ? n : e));
      i = e < 0 ? n : e + 3;
      continue;
    }
    if (xml.startsWith('<?', lt) || xml.startsWith('<!', lt)) {
      final e = xml.indexOf('>', lt + 2);
      i = e < 0 ? n : e + 1;
      continue;
    }
    final gt = _tagEnd(xml, lt + 1);
    if (gt < 0) break;
    var tag = xml.substring(lt + 1, gt);
    if (tag.startsWith('/')) {
      if (stack.length > 1) stack.removeLast();
      i = gt + 1;
      continue;
    }
    final selfClose = tag.endsWith('/');
    if (selfClose) tag = tag.substring(0, tag.length - 1);
    final sp = tag.indexOf(RegExp(r'\s'));
    final name = sp < 0 ? tag : tag.substring(0, sp);
    final attrs = <String, String>{};
    if (sp >= 0) {
      for (final m in _attrRe.allMatches(tag.substring(sp))) {
        attrs[m[1]!] = _decode(m[2] ?? m[3] ?? '');
      }
    }
    final el = WXml(name, attrs);
    stack.last.elements.add(el);
    if (!selfClose) stack.add(el);
    i = gt + 1;
  }
  return root.elements.isEmpty ? root : root.elements.first;
}
