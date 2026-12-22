// Ricerca automatica delle stampanti in rete (mdns_printers.dart) e scelta
// di quella da usare (resolvePacedPrinter).
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dart_pdf_editor_app/mdns_printers.dart';
import 'package:dart_pdf_editor_app/mdns_transport_base.dart';
import 'package:dart_pdf_editor_app/paced_print.dart';

/// Scrive un nome DNS: le etichette, poi o lo zero finale o un puntatore.
List<int> name(List<String> labels, {int? pointer}) {
  final b = BytesBuilder();
  for (final l in labels) {
    final bytes = utf8.encode(l);
    b.addByte(bytes.length);
    b.add(bytes);
  }
  if (pointer != null) {
    b.add([0xC0 | (pointer >> 8), pointer & 0xFF]);
  } else {
    b.addByte(0);
  }
  return b.toBytes();
}

List<int> record(List<int> owner, int type, List<int> rdata) => [
      ...owner,
      (type >> 8) & 0xFF, type & 0xFF, 0x80, 0x01, // tipo, classe IN
      0, 0, 0x11, 0x94, // ttl
      (rdata.length >> 8) & 0xFF, rdata.length & 0xFF,
      ...rdata,
    ];

List<int> message(List<List<int>> records) => [
      0, 0, 0x84, 0, 0, 0, 0, records.length, 0, 0, 0, 0,
      for (final r in records) ...r,
    ];

/// Un messaggio con tutto: PTR (con puntatore di compressione), SRV, TXT, A.
Uint8List fullAnswer({String instance = 'Pantum M7100DW Series'}) {
  // Il primo nome comincia all'offset 12: `_ipp._tcp.local`.
  final service = name(['_ipp', '_tcp', 'local']);
  final instanceName = name([instance], pointer: 12);
  List<int> txt(List<String> entries) => [
        for (final e in entries) ...[utf8.encode(e).length, ...utf8.encode(e)],
      ];
  return Uint8List.fromList(message([
    record(service, MdnsRecord.ptr, instanceName),
    record(instanceName, MdnsRecord.srv, [
      0, 0, 0, 0, 0x02, 0x77, // priorita', peso, porta 631
      ...name(['Pantum-M7100DW', 'local']),
    ]),
    record(instanceName, MdnsRecord.txtType, txt([
      'rp=ipp/print',
      'ty=Pantum M7100DW',
      'pdl=application/pdf,image/urf',
    ])),
    record(name(['Pantum-M7100DW', 'local']), MdnsRecord.a, [192, 168, 1, 57]),
  ]));
}

class FakeMdns implements MdnsTransport {
  FakeMdns(this.reply);

  /// Dato il tipo della domanda, i messaggi con cui rispondere.
  final List<Uint8List> Function(int type) reply;
  final _controller = StreamController<List<int>>.broadcast();
  final List<int> asked = [];

  @override
  void send(List<int> data) {
    final type = (data[data.length - 4] << 8) | data[data.length - 3];
    asked.add(type);
    for (final m in reply(type)) {
      scheduleMicrotask(() => _controller.add(m));
    }
  }

  @override
  Stream<List<int>> get messages => _controller.stream;

  @override
  Future<void> close() async {}
}

Future<void> turn(Duration _) => Future<void>.delayed(Duration.zero);

void main() {
  test('la domanda ha l\'intestazione, il nome e il tipo PTR', () {
    final q = buildMdnsQuery(['_ipp', '_tcp', 'local'], MdnsRecord.ptr);
    expect(q.sublist(4, 6), [0, 1]); // una domanda
    expect(q.sublist(q.length - 4), [0, 12, 0, 1]);
    expect(utf8.decode(q, allowMalformed: true), contains('_ipp'));
  });

  group('lettura di un messaggio', () {
    test('PTR, SRV, TXT e A, anche con i puntatori di compressione', () {
      final records = parseMdnsMessage(fullAnswer());
      expect(records.map((r) => r.type),
          [MdnsRecord.ptr, MdnsRecord.srv, MdnsRecord.txtType, MdnsRecord.a]);
      expect(records[0].target,
          ['Pantum M7100DW Series', '_ipp', '_tcp', 'local']);
      expect(records[1].port, 631);
      expect(records[1].target, ['Pantum-M7100DW', 'local']);
      expect(records[2].txt!['ty'], 'Pantum M7100DW');
      expect(records[3].address, '192.168.1.57');
    });

    test('un messaggio troncato non lancia errori', () {
      final bytes = fullAnswer();
      expect(() => parseMdnsMessage(bytes.sublist(0, 40)), returnsNormally);
      expect(() => parseMdnsMessage(Uint8List(3)), returnsNormally);
    });

    test('un puntatore che gira in tondo non blocca', () {
      final loop = Uint8List.fromList([
        0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0,
        0xC0, 0x0C, // punta a se' stesso
        0, 12, 0, 1, 0, 0, 0, 1, 0, 2, 0xC0, 0x0C,
      ]);
      expect(() => parseMdnsMessage(loop), returnsNormally);
    });
  });

  group('ricerca', () {
    test('trova la stampante con indirizzo, porta, modello e formati',
        () async {
      final transport = FakeMdns((_) => [fullAnswer()]);
      final found = await discoverIppPrinters(transport: transport, wait: turn);
      expect(found, hasLength(1));
      final p = found.single;
      expect(p.name, 'Pantum M7100DW Series');
      expect(p.host, '192.168.1.57');
      expect(p.port, 631);
      expect(p.address, 'ipp://192.168.1.57:631/ipp/print');
      expect(p.model, 'Pantum M7100DW');
      expect(p.formats, contains('application/pdf'));
    });

    test('quello che manca si chiede a parte (SRV/TXT, poi l\'indirizzo)',
        () async {
      final service = name(['_ipp', '_tcp', 'local']);
      final instanceName = name(['Stampante'], pointer: 12);
      final onlyPtr = Uint8List.fromList(
          message([record(service, MdnsRecord.ptr, instanceName)]));
      final full = fullAnswer(instance: 'Stampante');
      final transport = FakeMdns((type) {
        if (type == MdnsRecord.ptr) return [onlyPtr];
        // a ogni domanda successiva si risponde con tutto quello che c'e'
        return [full];
      });
      final found = await discoverIppPrinters(transport: transport, wait: turn);
      expect(found.single.host, '192.168.1.57');
      expect(transport.asked.first, MdnsRecord.ptr);
      expect(transport.asked, contains(MdnsRecord.any));
    });

    test('nessuna risposta: elenco vuoto', () async {
      final found = await discoverIppPrinters(
          transport: FakeMdns((_) => const []), wait: turn);
      expect(found, isEmpty);
    });
  });

  group('quale stampante usare', () {
    const one = FoundPrinter(name: 'Pantum', host: '192.168.1.57', port: 631);
    const two = FoundPrinter(name: 'Altra', host: '192.168.1.60', port: 631);
    Future<FoundPrinter?> neverAsk(List<FoundPrinter> _) async =>
        fail('non doveva chiedere');

    test('quella salvata risponde: si usa senza cercare', () async {
      final r = await resolvePacedPrinter(
        const PacedPrintSettings(host: '192.168.1.57'),
        choose: neverAsk,
        probe: (_) async => true,
        discover: () async => fail('non doveva cercare'),
      );
      expect(r.settings!.host, '192.168.1.57');
      expect(r.settings!.enabled, isTrue);
    });

    test('non risponde e ne trova una sola: si usa quella', () async {
      var searching = false;
      final r = await resolvePacedPrinter(
        const PacedPrintSettings(host: '192.168.1.99'),
        choose: neverAsk,
        probe: (_) async => false,
        onSearching: () => searching = true,
        discover: () async => [one],
      );
      expect(searching, isTrue);
      expect(r.settings!.host, 'ipp://192.168.1.57:631/ipp/print');
      expect(r.settings!.name, 'Pantum');
    });

    test('prima volta, senza indirizzo: cerca da sola', () async {
      final r = await resolvePacedPrinter(
        const PacedPrintSettings(),
        choose: neverAsk,
        discover: () async => [one],
      );
      expect(r.settings!.name, 'Pantum');
    });

    test('piu\' stampanti: ritrova quella col nome salvato', () async {
      final r = await resolvePacedPrinter(
        const PacedPrintSettings(host: '192.168.1.99', name: 'pantum'),
        choose: neverAsk,
        probe: (_) async => false,
        discover: () async => [two, one],
      );
      expect(r.settings!.host, one.address);
    });

    test('piu\' stampanti senza nome salvato: fa scegliere', () async {
      List<FoundPrinter>? offered;
      final r = await resolvePacedPrinter(
        const PacedPrintSettings(),
        choose: (found) async {
          offered = found;
          return two;
        },
        discover: () async => [one, two],
      );
      expect(offered, hasLength(2));
      expect(r.settings!.name, 'Altra');
    });

    test('nessuna stampante trovata: lo dice', () async {
      final r = await resolvePacedPrinter(
        const PacedPrintSettings(),
        choose: neverAsk,
        discover: () async => const [],
      );
      expect(r.settings, isNull);
      expect(r.noneFound, isTrue);
    });

    test('scelta annullata: niente impostazioni e non e\' "nessuna trovata"',
        () async {
      final r = await resolvePacedPrinter(
        const PacedPrintSettings(),
        choose: (_) async => null,
        discover: () async => [one, two],
      );
      expect(r.settings, isNull);
      expect(r.noneFound, isFalse);
    });
  });
}
