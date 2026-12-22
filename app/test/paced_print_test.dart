// Stampa un foglio alla volta con pausa (paced_print.dart): con una finta
// stampante in rete che risponde come IPP.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';

import 'package:dart_pdf_editor_app/ipp_client.dart';
import 'package:dart_pdf_editor_app/paced_print.dart';

import 'ipp_client_test.dart' show ippResponse;

/// Una stampante finta: conta i lavori e risponde allo stato come vuole il
/// test.
class FakePrinter {
  FakePrinter({
    this.jamReplies = 0,
    this.jobState = 9,
    this.jobInfoStatus = 0x0000,
    this.formats = const ['application/pdf', 'image/jpeg'],
  });

  /// Quante volte di fila "Get-Printer-Attributes" risponde carta inceppata.
  int jamReplies;
  final int jobState;
  final int jobInfoStatus;
  final List<String> formats;
  final List<String> log = [];
  int jobs = 0;

  int get prints => log.where((e) => e == 'print').length;

  IppClient client() => IppClient(
        Uri.parse('ipp://192.168.1.50:631/ipp/print'),
        client: MockClient((http.Request request) async {
          final body = request.bodyBytes;
          final op = (body[2] << 8) | body[3];
          Uint8List reply;
          switch (op) {
            case 0x000B:
              log.add('info');
              final jam = jamReplies > 0;
              if (jam) jamReplies--;
              reply = ippResponse(0x0000, [
                (IppTag.printerAttributes, [
                  const IppAttr(IppTag.textWithoutLanguage,
                      'printer-make-and-model', ['Pantum finta']),
                  const IppAttr(IppTag.enumeration, 'printer-state', [3]),
                  IppAttr(IppTag.keyword, 'printer-state-reasons',
                      [jam ? 'media-jam-error' : 'none']),
                  IppAttr(IppTag.mimeMediaType, 'document-format-supported',
                      formats),
                ]),
              ]);
            case 0x0002:
              log.add('print');
              jobs++;
              reply = ippResponse(0x0000, [
                (IppTag.jobAttributes, [
                  IppAttr(IppTag.integer, 'job-id', [jobs]),
                ]),
              ]);
            case 0x0009:
              log.add('job');
              reply = jobInfoStatus != 0
                  ? ippResponse(jobInfoStatus, const [])
                  : ippResponse(0x0000, [
                      (IppTag.jobAttributes, [
                        IppAttr(IppTag.enumeration, 'job-state', [jobState]),
                      ]),
                    ]);
            case 0x0008:
              log.add('cancel');
              reply = ippResponse(0x0000, const []);
            default:
              reply = ippResponse(0x0501, const []);
          }
          return http.Response.bytes(reply, 200);
        }),
      );
}

class RecordingNotifier implements PacedPrintNotifier {
  final List<String> events = [];

  @override
  void begin() => events.add('begin');

  @override
  void update(String text) => events.add('update');

  @override
  void end({required String title, required String text}) =>
      events.add('end: $title');
}

void main() {
  Uint8List sheets(int n) => PdfMerger.merge(
      [for (var i = 0; i < n; i++) buildClassicPdf()]);

  const settings = PacedPrintSettings(
      enabled: true, host: '192.168.1.50', pauseSeconds: 20);

  late PacedPrint paced;
  late List<Duration> delays;
  Future<void> delay(Duration d) async => delays.add(d);

  setUp(() {
    paced = PacedPrint();
    delays = [];
  });

  int seconds(int s) => delays.where((d) => d == Duration(seconds: s)).length;

  test('tre fogli: uno alla volta, con 20 secondi di pausa tra uno e l\'altro',
      () async {
    final printer = FakePrinter();
    final notifier = RecordingNotifier();
    await paced.start(
      sheets: sheets(3),
      title: 'Prova',
      settings: settings,
      client: printer.client(),
      notifier: notifier,
      delay: delay,
    );
    expect(printer.prints, 3);
    // la pausa c'e' tra i fogli, non dopo l'ultimo: 2 volte 20 secondi
    expect(seconds(1), 40);
    expect(paced.status.value.phase, PacedPrintPhase.done);
    expect(notifier.events.first, 'begin');
    expect(notifier.events.last, 'end: Stampa finita');
  });

  test('ogni foglio parte solo dopo che la stampante ha detto "finito"',
      () async {
    final printer = FakePrinter();
    await paced.start(
      sheets: sheets(2),
      title: 'Prova',
      settings: const PacedPrintSettings(
          enabled: true, host: '192.168.1.50', pauseSeconds: 0),
      client: printer.client(),
      delay: delay,
    );
    final order = printer.log.where((e) => e == 'print' || e == 'job').toList();
    expect(order, ['print', 'job', 'print', 'job']);
  });

  test('carta inceppata: aspetta che si risolva prima di mandare il foglio',
      () async {
    final printer = FakePrinter(jamReplies: 2);
    final phases = <PacedPrintPhase>[];
    paced.status.addListener(() => phases.add(paced.status.value.phase));
    await paced.start(
      sheets: sheets(2),
      title: 'Prova',
      settings: settings,
      client: printer.client(),
      delay: delay,
    );
    expect(phases, contains(PacedPrintPhase.waitingPrinter));
    expect(seconds(5), 2);
    expect(printer.prints, 2);
    expect(paced.status.value.phase, PacedPrintPhase.done);
  });

  test('"Ferma" durante la pausa non manda gli altri fogli', () async {
    final printer = FakePrinter();
    var cancelled = false;
    await paced.start(
      sheets: sheets(3),
      title: 'Prova',
      settings: settings,
      client: printer.client(),
      delay: (d) async {
        delays.add(d);
        if (!cancelled && d == const Duration(seconds: 1)) {
          cancelled = true;
          await paced.cancel();
        }
      },
    );
    expect(printer.prints, 1);
    expect(paced.status.value.phase, PacedPrintPhase.cancelled);
    expect(paced.status.value.sheet, 1);
  });

  test('lavoro interrotto dalla stampante: si ferma con un messaggio',
      () async {
    final printer = FakePrinter(jobState: 8);
    await paced.start(
      sheets: sheets(3),
      title: 'Prova',
      settings: settings,
      client: printer.client(),
      delay: delay,
    );
    expect(printer.prints, 1);
    expect(paced.status.value.phase, PacedPrintPhase.failed);
    expect(paced.status.value.message, contains('interrotto'));
  });

  test('lavoro non piu\' in elenco (404 IPP): vale come finito', () async {
    final printer = FakePrinter(jobInfoStatus: 0x0406);
    await paced.start(
      sheets: sheets(3),
      title: 'Prova',
      settings: const PacedPrintSettings(
          enabled: true, host: '192.168.1.50', pauseSeconds: 0),
      client: printer.client(),
      delay: delay,
    );
    expect(printer.prints, 3);
    expect(paced.status.value.phase, PacedPrintPhase.done);
  });

  test('una stampante che non accetta PDF ne\' JPEG non stampa niente',
      () async {
    final printer = FakePrinter(formats: const ['image/urf']);
    await paced.start(
      sheets: sheets(2),
      title: 'Prova',
      settings: settings,
      client: printer.client(),
      delay: delay,
    );
    expect(printer.prints, 0);
    expect(paced.status.value.phase, PacedPrintPhase.failed);
    expect(paced.status.value.message, contains('image/urf'));
  });

  test('un indirizzo non valido non parte', () async {
    await paced.start(
      sheets: sheets(1),
      title: 'Prova',
      settings: const PacedPrintSettings(enabled: true, host: ''),
      delay: delay,
    );
    expect(paced.status.value.phase, PacedPrintPhase.failed);
  });

  test('il testo dello stato dice foglio e secondi', () {
    const pausing = PacedPrintStatus(PacedPrintPhase.pausing,
        sheet: 3, total: 10, secondsLeft: 18);
    expect(pausing.text, contains('Foglio 3 di 10'));
    expect(pausing.text, contains('18 s'));
    expect(pausing.running, isTrue);
    expect(const PacedPrintStatus(PacedPrintPhase.done, total: 10).running,
        isFalse);
  });
}
