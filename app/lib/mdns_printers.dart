import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'mdns_transport_base.dart';
import 'mdns_transport_stub.dart'
    if (dart.library.io) 'mdns_transport_io.dart' as platform;

/// Una stampante in rete trovata da sola (si annuncia come `_ipp._tcp`,
/// quello che fanno AirPrint e Mopria).
class FoundPrinter {
  const FoundPrinter({
    required this.name,
    required this.host,
    required this.port,
    this.path = 'ipp/print',
    this.model,
    this.formats = const [],
  });

  /// Il nome con cui si annuncia, per esempio `Pantum M7100DW Series`.
  final String name;

  /// L'indirizzo IP (o il nome in rete se l'IP non e' arrivato).
  final String host;
  final int port;

  /// Il percorso IPP (`rp`): quasi sempre `ipp/print`.
  final String path;
  final String? model;
  final List<String> formats;

  /// L'indirizzo completo per parlarle.
  String get address => 'ipp://$host:$port/$path';

  String get label => model != null && model!.isNotEmpty && model != name
      ? '$name ($model)'
      : name;
}

/// Un record di un messaggio mDNS, solo i tipi che servono.
class MdnsRecord {
  const MdnsRecord(
    this.name,
    this.type, {
    this.target,
    this.port,
    this.txt,
    this.address,
  });

  static const a = 1;
  static const ptr = 12;
  static const txtType = 16;
  static const srv = 33;
  static const any = 255;

  final List<String> name;
  final int type;

  /// PTR: l'istanza; SRV: il nome del dispositivo.
  final List<String>? target;
  final int? port;
  final Map<String, String>? txt;

  /// A: l'indirizzo IPv4.
  final String? address;
}

/// Chiave per confrontare i nomi (le maiuscole non contano nel DNS).
String mdnsKey(List<String> labels) =>
    labels.map((l) => l.toLowerCase()).join('\u0001');

/// La domanda mDNS per [labels] del tipo [type].
Uint8List buildMdnsQuery(List<String> labels, int type) {
  final out = BytesBuilder();
  out.add([0x49, 0x50, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]); // id, flag, 1 domanda
  for (final label in labels) {
    final bytes = utf8.encode(label);
    out.addByte(bytes.length);
    out.add(bytes);
  }
  out.addByte(0);
  out.add([(type >> 8) & 0xFF, type & 0xFF, 0, 1]); // tipo, classe IN
  return out.toBytes();
}

/// Legge un messaggio mDNS e ne torna i record che servono. Un messaggio
/// rotto o troncato non lancia errori: si tiene quello che si e' letto.
List<MdnsRecord> parseMdnsMessage(List<int> bytes) {
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final records = <MdnsRecord>[];
  if (data.length < 12) return records;
  final view = ByteData.sublistView(data);

  // Legge un nome (con i puntatori di compressione); [next] e' dove si
  // continua nel messaggio.
  (List<String>, int)? readName(int start) {
    final labels = <String>[];
    var pos = start;
    var next = -1;
    var hops = 0;
    while (true) {
      if (pos >= data.length) return null;
      final len = data[pos];
      if (len == 0) {
        if (next < 0) next = pos + 1;
        return (labels, next);
      }
      if (len & 0xC0 == 0xC0) {
        if (pos + 1 >= data.length || ++hops > 16) return null;
        if (next < 0) next = pos + 2;
        pos = ((len & 0x3F) << 8) | data[pos + 1];
        continue;
      }
      if (pos + 1 + len > data.length) return null;
      labels.add(utf8.decode(data.sublist(pos + 1, pos + 1 + len),
          allowMalformed: true));
      pos += 1 + len;
    }
  }

  final questions = view.getUint16(4);
  final total = view.getUint16(6) + view.getUint16(8) + view.getUint16(10);
  var pos = 12;
  for (var i = 0; i < questions; i++) {
    final name = readName(pos);
    if (name == null) return records;
    pos = name.$2 + 4;
  }
  for (var i = 0; i < total; i++) {
    final name = readName(pos);
    if (name == null || name.$2 + 10 > data.length) return records;
    pos = name.$2;
    final type = view.getUint16(pos);
    final length = view.getUint16(pos + 8);
    final start = pos + 10;
    if (start + length > data.length) return records;
    pos = start + length;
    switch (type) {
      case MdnsRecord.ptr:
        final target = readName(start);
        if (target != null) {
          records.add(MdnsRecord(name.$1, type, target: target.$1));
        }
      case MdnsRecord.srv:
        if (length >= 7) {
          final target = readName(start + 6);
          if (target != null) {
            records.add(MdnsRecord(name.$1, type,
                target: target.$1, port: view.getUint16(start + 4)));
          }
        }
      case MdnsRecord.txtType:
        final txt = <String, String>{};
        var p = start;
        while (p < start + length) {
          final l = data[p++];
          if (l == 0 || p + l > start + length) break;
          final entry = utf8.decode(data.sublist(p, p + l), allowMalformed: true);
          p += l;
          final eq = entry.indexOf('=');
          if (eq > 0) txt[entry.substring(0, eq).toLowerCase()] = entry.substring(eq + 1);
        }
        records.add(MdnsRecord(name.$1, type, txt: txt));
      case MdnsRecord.a:
        if (length == 4) {
          records.add(MdnsRecord(name.$1, type,
              address: data.sublist(start, start + 4).join('.')));
        }
      default:
        break;
    }
  }
  return records;
}

/// Cerca nella rete locale le stampanti che si annunciano come IPP (AirPrint
/// e Mopria): tutte quelle che il telefono vede quando stampa da solo. Torna
/// l'elenco, anche vuoto. Le domande partono da una porta qualsiasi, cosi' le
/// risposte tornano dirette (mDNS "legacy unicast") e non serve il permesso
/// multicast di Android.
Future<List<FoundPrinter>> discoverIppPrinters({
  MdnsTransport? transport,
  Duration timeout = const Duration(seconds: 4),
  Future<void> Function(Duration)? wait,
}) async {
  final t = transport ?? await platform.openMdnsTransport();
  if (t == null) return const [];
  final pause = wait ?? (Duration d) => Future<void>.delayed(d);
  const service = ['_ipp', '_tcp', 'local'];
  final serviceKey = mdnsKey(service);
  final instances = <String, List<String>>{};
  final srv = <String, ({List<String> target, int port})>{};
  final txt = <String, Map<String, String>>{};
  final addresses = <String, String>{};

  final sub = t.messages.listen((message) {
    for (final r in parseMdnsMessage(message)) {
      switch (r.type) {
        case MdnsRecord.ptr:
          if (mdnsKey(r.name) == serviceKey && r.target != null) {
            instances[mdnsKey(r.target!)] = r.target!;
          }
        case MdnsRecord.srv:
          if (r.target != null && r.port != null) {
            srv[mdnsKey(r.name)] = (target: r.target!, port: r.port!);
          }
        case MdnsRecord.txtType:
          txt[mdnsKey(r.name)] = r.txt ?? const {};
        case MdnsRecord.a:
          if (r.address != null) {
            addresses.putIfAbsent(mdnsKey(r.name), () => r.address!);
          }
      }
    }
  });
  try {
    t.send(buildMdnsQuery(service, MdnsRecord.ptr));
    await pause(timeout * 0.5);
    // Quello che non e' arrivato insieme all'annuncio si chiede a parte.
    for (final entry in instances.entries) {
      if (!srv.containsKey(entry.key) || !txt.containsKey(entry.key)) {
        t.send(buildMdnsQuery(entry.value, MdnsRecord.any));
      }
    }
    await pause(const Duration(milliseconds: 600));
    for (final s in srv.values) {
      if (!addresses.containsKey(mdnsKey(s.target))) {
        t.send(buildMdnsQuery(s.target, MdnsRecord.a));
      }
    }
    await pause(timeout * 0.5 - const Duration(milliseconds: 600));
  } finally {
    await sub.cancel();
    await t.close();
  }

  final found = <FoundPrinter>[];
  for (final entry in instances.entries) {
    final s = srv[entry.key];
    if (s == null) continue;
    final info = txt[entry.key] ?? const <String, String>{};
    final host = addresses[mdnsKey(s.target)] ?? s.target.join('.');
    final rp = (info['rp'] ?? 'ipp/print').replaceAll(RegExp(r'^/+'), '');
    found.add(FoundPrinter(
      name: entry.value.first,
      host: host,
      port: s.port,
      path: rp.isEmpty ? 'ipp/print' : rp,
      model: info['ty'],
      formats: (info['pdl'] ?? '')
          .split(',')
          .where((f) => f.isNotEmpty)
          .toList(),
    ));
  }
  found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return found;
}
