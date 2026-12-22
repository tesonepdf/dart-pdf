// Client IPP (ipp_client.dart): come si scrive una richiesta, come si legge
// una risposta e come si capisce se la stampante e' ferma.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:dart_pdf_editor_app/ipp_client.dart';

/// Una risposta IPP fatta a mano: [groups] sono coppie (tipo di gruppo,
/// attributi). Un attributo con piu' valori ripete il nome vuoto.
Uint8List ippResponse(int status, List<(int, List<IppAttr>)> groups,
    {List<List<int>> rawAfter = const []}) {
  final b = BytesBuilder();
  b.add([1, 1, (status >> 8) & 0xFF, status & 0xFF, 0, 0, 0, 1]);
  for (final (tag, attrs) in groups) {
    b.addByte(tag);
    for (final a in attrs) {
      for (var i = 0; i < a.values.length; i++) {
        b.addByte(a.tag);
        final name = i == 0 ? utf8.encode(a.name) : <int>[];
        b.add([(name.length >> 8) & 0xFF, name.length & 0xFF]);
        b.add(name);
        final v = a.values[i];
        final List<int> bytes;
        if (a.tag == IppTag.integer || a.tag == IppTag.enumeration) {
          final n = v as int;
          bytes = [(n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255];
        } else if (a.tag == IppTag.boolean) {
          bytes = [(v as bool) ? 1 : 0];
        } else {
          bytes = utf8.encode('$v');
        }
        b.add([(bytes.length >> 8) & 0xFF, bytes.length & 0xFF]);
        b.add(bytes);
      }
    }
    for (final raw in rawAfter) {
      b.add(raw);
    }
  }
  b.addByte(IppTag.endOfAttributes);
  return b.toBytes();
}

/// Una collezione `media-col-database` con dentro un valore: va saltata.
List<int> collection() {
  final b = BytesBuilder();
  void attr(int tag, String name, List<int> value) {
    b.addByte(tag);
    final n = utf8.encode(name);
    b.add([(n.length >> 8) & 0xFF, n.length & 0xFF]);
    b.add(n);
    b.add([(value.length >> 8) & 0xFF, value.length & 0xFF]);
    b.add(value);
  }

  attr(IppTag.beginCollection, 'media-col-database', const []);
  attr(0x4A, '', utf8.encode('media-size'));
  attr(IppTag.integer, '', [0, 0, 0, 7]);
  attr(IppTag.endCollection, '', const []);
  return b.toBytes();
}

void main() {
  test('una richiesta ha versione, operazione, numero e fine attributi', () {
    final bytes = encodeIppRequest(
      operation: IppOperation.getPrinterAttributes,
      requestId: 5,
      operationAttributes: const [
        IppAttr(IppTag.charset, 'attributes-charset', ['utf-8']),
      ],
    );
    expect(bytes.sublist(0, 2), [1, 1]);
    expect(bytes.sublist(2, 4), [0x00, 0x0B]);
    expect(bytes.sublist(4, 8), [0, 0, 0, 5]);
    expect(bytes[8], IppTag.operationAttributes);
    expect(bytes.last, IppTag.endOfAttributes);
    expect(utf8.decode(bytes, allowMalformed: true),
        contains('attributes-charset'));
  });

  test('il documento si scrive dopo la fine degli attributi', () {
    final doc = Uint8List.fromList([1, 2, 3, 4]);
    final bytes = encodeIppRequest(
      operation: IppOperation.printJob,
      requestId: 1,
      operationAttributes: const [
        IppAttr(IppTag.charset, 'attributes-charset', ['utf-8']),
      ],
      document: doc,
    );
    expect(bytes.sublist(bytes.length - 4), [1, 2, 3, 4]);
    expect(bytes[bytes.length - 5], IppTag.endOfAttributes);
  });

  test('piu\' valori dello stesso attributo hanno il nome vuoto dopo il primo',
      () {
    final bytes = encodeIppRequest(
      operation: IppOperation.getPrinterAttributes,
      requestId: 1,
      operationAttributes: const [
        IppAttr(IppTag.keyword, 'requested-attributes', ['a', 'b']),
      ],
    );
    final text = latin1.decode(bytes);
    expect(text.split('requested-attributes').length, 2);
  });

  group('lettura della risposta', () {
    test('stato, nome, stato stampante, motivi e formati', () {
      final bytes = ippResponse(0x0000, [
        (IppTag.operationAttributes, [
          const IppAttr(IppTag.charset, 'attributes-charset', ['utf-8']),
        ]),
        (IppTag.printerAttributes, [
          const IppAttr(IppTag.nameWithoutLanguage, 'printer-name', ['Pantum']),
          const IppAttr(IppTag.enumeration, 'printer-state', [3]),
          const IppAttr(IppTag.keyword, 'printer-state-reasons',
              ['media-jam-error', 'toner-low-warning']),
          const IppAttr(IppTag.mimeMediaType, 'document-format-supported',
              ['application/pdf', 'image/jpeg']),
          const IppAttr(IppTag.boolean, 'printer-is-accepting-jobs', [true]),
        ]),
      ]);
      final response = decodeIppResponse(bytes);
      expect(response.ok, isTrue);
      final p = response.group(IppTag.printerAttributes)!;
      expect(p.text('printer-name'), 'Pantum');
      expect(p.integer('printer-state'), 3);
      expect(p.texts('printer-state-reasons'),
          ['media-jam-error', 'toner-low-warning']);
      expect(p.texts('document-format-supported'),
          ['application/pdf', 'image/jpeg']);
      expect(p.values('printer-is-accepting-jobs'), [true]);
    });

    test('le collezioni si saltano senza perdere il filo', () {
      final bytes = ippResponse(
        0x0000,
        [
          (IppTag.printerAttributes, [
            const IppAttr(IppTag.nameWithoutLanguage, 'printer-name', ['A']),
          ]),
        ],
        rawAfter: [
          collection(),
          [
            // dopo la collezione c'e' un altro attributo normale
            IppTag.nameWithoutLanguage, 0, 12,
            ...utf8.encode('printer-info'), 0, 2, 0x4F, 0x4B,
          ],
        ],
      );
      final p = decodeIppResponse(bytes).group(IppTag.printerAttributes)!;
      expect(p.text('printer-name'), 'A');
      expect(p.text('printer-info'), 'OK');
      expect(p.attributes.containsKey('media-col-database'), isFalse);
    });

    test('uno stato di errore non e\' ok', () {
      final bytes = ippResponse(0x0406, const []);
      expect(decodeIppResponse(bytes).ok, isFalse);
      expect(decodeIppResponse(bytes).statusCode, 0x0406);
    });

    test('una risposta troppo corta lancia un errore', () {
      expect(() => decodeIppResponse(Uint8List(3)), throwsA(isA<IppException>()));
    });
  });

  group('la stampante e\' ferma?', () {
    test('inceppamento e vassoio vuoto fermano', () {
      expect(IppPrinterInfo.isBlockingReason('media-jam-error'), isTrue);
      expect(IppPrinterInfo.isBlockingReason('media-jam'), isTrue);
      expect(IppPrinterInfo.isBlockingReason('media-empty-error'), isTrue);
      expect(IppPrinterInfo.isBlockingReason('door-open-error'), isTrue);
      expect(IppPrinterInfo.isBlockingReason('paused'), isTrue);
    });

    test('gli avvisi e "none" non fermano', () {
      expect(IppPrinterInfo.isBlockingReason('none'), isFalse);
      expect(IppPrinterInfo.isBlockingReason('toner-low-warning'), isFalse);
      expect(IppPrinterInfo.isBlockingReason('media-empty-warning'), isFalse);
      expect(IppPrinterInfo.isBlockingReason('media-low-report'), isFalse);
    });

    test('blockingReasons tiene solo quelli che fermano', () {
      const info = IppPrinterInfo(
          stateReasons: ['toner-low-warning', 'media-jam-error']);
      expect(info.blockingReasons, ['media-jam-error']);
    });
  });

  group('indirizzo', () {
    test('solo l\'IP diventa ipp con porta e percorso', () {
      final uri = IppClient.parseAddress('192.168.1.50')!;
      expect(uri.scheme, 'ipp');
      expect(uri.host, '192.168.1.50');
      expect(uri.path, '/ipp/print');
    });

    test('con porta e percorso resta com\'e\'', () {
      final uri = IppClient.parseAddress('ipp://stampante.local:8631/p')!;
      expect(uri.port, 8631);
      expect(uri.path, '/p');
    });

    test('vuoto o strano non e\' un indirizzo', () {
      expect(IppClient.parseAddress('  '), isNull);
      expect(IppClient.parseAddress('ftp://x'), isNull);
    });
  });

  group('IppClient', () {
    late List<Uint8List> bodies;
    late List<Map<String, String>> headers;

    IppClient clientReplying(Uint8List Function(Uint8List body) reply) {
      bodies = [];
      headers = [];
      return IppClient(
        Uri.parse('ipp://192.168.1.50:631/ipp/print'),
        client: MockClient((request) async {
          bodies.add(request.bodyBytes);
          headers.add(request.headers);
          return http.Response.bytes(reply(request.bodyBytes), 200);
        }),
      );
    }

    test('printerInfo chiede a /ipp/print e legge la risposta', () async {
      final client = clientReplying((_) => ippResponse(0x0000, [
            (IppTag.printerAttributes, [
              const IppAttr(IppTag.textWithoutLanguage,
                  'printer-make-and-model', ['Pantum 6005']),
              const IppAttr(IppTag.enumeration, 'printer-state', [3]),
              const IppAttr(
                  IppTag.keyword, 'printer-state-reasons', ['none']),
              const IppAttr(IppTag.mimeMediaType,
                  'document-format-supported', ['application/pdf']),
            ]),
          ]));
      final info = await client.printerInfo();
      expect(info.model, 'Pantum 6005');
      expect(info.supportsPdf, isTrue);
      expect(info.blockingReasons, isEmpty);
      expect(headers.single['content-type'], contains('application/ipp'));
      expect(bodies.single.sublist(2, 4), [0x00, 0x0B]);
      expect(utf8.decode(bodies.single, allowMalformed: true),
          contains('ipp://192.168.1.50:631/ipp/print'));
    });

    test('printJob manda il documento e torna il numero del lavoro', () async {
      final client = clientReplying((_) => ippResponse(0x0001, [
            (IppTag.jobAttributes, [
              const IppAttr(IppTag.integer, 'job-id', [42]),
            ]),
          ]));
      final data = Uint8List.fromList(utf8.encode('%PDF-prova'));
      final id = await client.printJob(data,
          format: 'application/pdf', jobName: 'Prova (1/3)');
      expect(id, 42);
      expect(bodies.single.sublist(2, 4), [0x00, 0x02]);
      final text = utf8.decode(bodies.single, allowMalformed: true);
      expect(text, contains('application/pdf'));
      expect(text, contains('Prova (1/3)'));
      expect(text.endsWith('%PDF-prova'), isTrue);
    });

    test('jobInfo legge lo stato del lavoro', () async {
      final client = clientReplying((_) => ippResponse(0x0000, [
            (IppTag.jobAttributes, [
              const IppAttr(IppTag.enumeration, 'job-state', [9]),
              const IppAttr(IppTag.keyword, 'job-state-reasons',
                  ['job-completed-successfully']),
              const IppAttr(IppTag.integer, 'job-media-sheets-completed', [1]),
            ]),
          ]));
      final job = await client.jobInfo(42);
      expect(job.completed, isTrue);
      expect(job.finished, isTrue);
      expect(job.sheets, 1);
      expect(job.stateName, 'finito');
    });

    test('uno stato di errore diventa un errore con il codice', () async {
      final client = clientReplying((_) => ippResponse(0x0406, const []));
      await expectLater(
          client.jobInfo(1),
          throwsA(isA<IppException>()
              .having((e) => e.statusCode, 'statusCode', 0x0406)));
    });

    test('un HTTP diverso da 200 e\' un errore', () async {
      final client = IppClient(
        Uri.parse('ipp://192.168.1.50/ipp/print'),
        client: MockClient((request) async => http.Response('no', 500)),
      );
      await expectLater(client.printerInfo(), throwsA(isA<IppException>()));
    });
  });
}
