import 'dart:async';
import 'dart:typed_data';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';
import 'ipp_client.dart';
import 'ipp_print.dart';
import 'mdns_printers.dart';

/// Le scelte per "Stampa un foglio alla volta": acceso o spento, l'indirizzo
/// della stampante in rete e i secondi di pausa tra un foglio e l'altro.
class PacedPrintSettings {
  const PacedPrintSettings({
    this.enabled = false,
    this.host = '',
    this.name = '',
    this.pauseSeconds = 20,
  });

  final bool enabled;

  /// Il nome con cui la stampante si annuncia in rete (`Pantum M7100DW
  /// Series`): serve a ritrovarla da sola se cambia l'indirizzo.
  final String name;

  /// L'indirizzo della stampante, come lo scrive l'utente (`192.168.1.50`).
  final String host;
  final int pauseSeconds;

  /// Le pause tra un foglio e l'altro tra cui scegliere.
  static const pauseChoices = [10, 20, 30, 45, 60, 90];

  static const _enabledKey = 'print.paced.enabled';
  static const _hostKey = 'print.paced.host';
  static const _nameKey = 'print.paced.name';
  static const _pauseKey = 'print.paced.pause';

  /// Solo telefoni: sul computer la stampa dalla coda di Windows ha gia' le
  /// sue impostazioni.
  static bool get platformSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Acceso e con un indirizzo valido: la stampa usa i fogli uno alla volta.
  bool get usable => enabled && IppClient.parseAddress(host) != null;

  PacedPrintSettings copyWith({
    bool? enabled,
    String? host,
    String? name,
    int? pauseSeconds,
  }) =>
      PacedPrintSettings(
        enabled: enabled ?? this.enabled,
        host: host ?? this.host,
        name: name ?? this.name,
        pauseSeconds: pauseSeconds ?? this.pauseSeconds,
      );

  static Future<PacedPrintSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return PacedPrintSettings(
      enabled: prefs.getBool(_enabledKey) ?? false,
      host: prefs.getString(_hostKey) ?? '',
      name: prefs.getString(_nameKey) ?? '',
      pauseSeconds: prefs.getInt(_pauseKey) ?? 20,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, enabled);
    await prefs.setString(_hostKey, host.trim());
    await prefs.setString(_nameKey, name);
    await prefs.setInt(_pauseKey, pauseSeconds);
  }
}

/// Com'e' andata la ricerca della stampante da usare.
class PacedPrinterResolution {
  const PacedPrinterResolution(this.settings, {this.noneFound = false});

  /// Le impostazioni pronte (con indirizzo e nome), o null.
  final PacedPrintSettings? settings;

  /// Vero se in rete non si e' trovata nessuna stampante (se invece e'
  /// null senza questo, l'utente ha annullato la scelta).
  final bool noneFound;
}

/// Trova da sola la stampante da usare, come fa "Stampa…": prova quella
/// salvata; se non risponde (l'indirizzo e' cambiato, o e' la prima volta) la
/// cerca in rete. Se ne trova una sola la usa; se ne trova di piu' ritrova
/// quella col nome salvato o, se non c'e', fa scegliere con [choose].
Future<PacedPrinterResolution> resolvePacedPrinter(
  PacedPrintSettings saved, {
  required Future<FoundPrinter?> Function(List<FoundPrinter> found) choose,
  void Function()? onSearching,
  Future<List<FoundPrinter>> Function()? discover,
  Future<bool> Function(Uri uri)? probe,
}) async {
  final ready = saved.copyWith(enabled: true);
  final uri = IppClient.parseAddress(ready.host);
  if (uri != null && await (probe ?? _probePrinter)(uri)) {
    return PacedPrinterResolution(ready);
  }
  onSearching?.call();
  final found = await (discover ?? discoverIppPrinters)();
  if (found.isEmpty) return const PacedPrinterResolution(null, noneFound: true);
  final wanted = ready.name.toLowerCase();
  final sameName = [
    for (final f in found)
      if (wanted.isNotEmpty && f.name.toLowerCase() == wanted) f,
  ];
  final FoundPrinter? pick = sameName.length == 1
      ? sameName.first
      : found.length == 1
          ? found.first
          : await choose(found);
  if (pick == null) return const PacedPrinterResolution(null);
  return PacedPrinterResolution(
      ready.copyWith(host: pick.address, name: pick.name));
}

Future<bool> _probePrinter(Uri uri) async {
  final client = IppClient(uri, timeout: const Duration(seconds: 4));
  try {
    await client.printerInfo();
    return true;
  } catch (_) {
    return false;
  } finally {
    client.close();
  }
}

/// A che punto e' la stampa a fogli.
enum PacedPrintPhase {
  idle,
  preparing,
  waitingPrinter,
  printing,
  pausing,
  done,
  failed,
  cancelled,
}

/// Lo stato della stampa a fogli, da mostrare in Impostazioni e nella notifica.
class PacedPrintStatus {
  const PacedPrintStatus(
    this.phase, {
    this.sheet = 0,
    this.total = 0,
    this.secondsLeft,
    this.message = '',
  });

  const PacedPrintStatus.idle() : this(PacedPrintPhase.idle);

  final PacedPrintPhase phase;

  /// Il foglio di cui si parla (da 1) e quanti sono in tutto.
  final int sheet;
  final int total;
  final int? secondsLeft;
  final String message;

  bool get running =>
      phase == PacedPrintPhase.preparing ||
      phase == PacedPrintPhase.waitingPrinter ||
      phase == PacedPrintPhase.printing ||
      phase == PacedPrintPhase.pausing;

  String get text => switch (phase) {
        PacedPrintPhase.idle => '',
        PacedPrintPhase.preparing => 'Preparo la stampa…',
        PacedPrintPhase.printing => 'Foglio $sheet di $total in stampa…',
        PacedPrintPhase.pausing =>
          'Foglio $sheet di $total stampato. Prossimo fra $secondsLeft s',
        PacedPrintPhase.waitingPrinter =>
          'Stampante ferma ($message). Aspetto, foglio $sheet di $total',
        PacedPrintPhase.done => 'Stampa finita: $total fogli',
        PacedPrintPhase.failed =>
          'Stampa interrotta al foglio $sheet di $total: $message',
        PacedPrintPhase.cancelled =>
          'Stampa fermata al foglio $sheet di $total',
      };
}

/// Chi tiene viva la stampa quando l'app non e' piu' davanti e ne mostra lo
/// stato (su Android un servizio in primo piano con la notifica).
abstract class PacedPrintNotifier {
  void begin();
  void update(String text);
  void end({required String title, required String text});
}

/// Android: servizio in primo piano con notifica, cosi' la stampa va avanti
/// anche passando ad altre app o con lo schermo spento. Su iPhone iOS non
/// lo permette: l'app deve restare aperta.
class AndroidPacedPrintNotifier implements PacedPrintNotifier {
  const AndroidPacedPrintNotifier();

  static const _channel = MethodChannel('dev.milanko.dartpdf/print_service');

  void _invoke(String method, [Object? arguments]) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    unawaited(_channel
        .invokeMethod<void>(method, arguments)
        .catchError((Object _) {}));
  }

  @override
  void begin() => _invoke('start');

  @override
  void update(String text) => _invoke('update', {'text': text});

  @override
  void end({required String title, required String text}) =>
      _invoke('end', {'title': title, 'text': text});
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// Stampa un foglio alla volta, da soli: manda il foglio alla stampante in
/// rete (IPP), aspetta che la stampante dica che il lavoro e' finito, poi
/// aspetta la pausa scelta e manda il successivo. Se la stampante segnala un
/// blocco (carta inceppata, vassoio vuoto, sportello aperto) aspetta che si
/// risolva. Tutto quello che succede va nel log "Stampa a fogli".
class PacedPrint {
  PacedPrint();

  static final PacedPrint instance = PacedPrint();

  final ValueNotifier<PacedPrintStatus> status =
      ValueNotifier(const PacedPrintStatus.idle());

  bool _cancel = false;
  IppClient? _activeClient;
  int? _activeJob;

  bool get running => status.value.running;

  void _set(PacedPrintStatus value, PacedPrintNotifier? notifier) {
    status.value = value;
    if (value.running) notifier?.update(value.text);
  }

  void _log(String message) => AppLog.instance.info('Stampa a fogli', message);

  /// Ferma la stampa: annulla il lavoro in corso e non manda gli altri.
  Future<void> cancel() async {
    _cancel = true;
    final client = _activeClient;
    final job = _activeJob;
    if (client != null && job != null) {
      try {
        await client.cancelJob(job);
      } catch (_) {
        // se la stampante non risponde, il resto si ferma lo stesso
      }
    }
  }

  void _checkCancelled() {
    if (_cancel) throw const _Cancelled();
  }

  /// Stampa i fogli di [sheets] (un PDF con un foglio per pagina) uno alla
  /// volta. Torna quando la stampa e' finita, fermata o interrotta: il
  /// risultato sta in [status]. Non lancia errori di stampa.
  Future<void> start({
    required Uint8List sheets,
    required String title,
    required PacedPrintSettings settings,
    IppClient? client,
    String sides = 'one-sided',
    PacedPrintNotifier? notifier,
    Future<void> Function(Duration)? delay,
    Duration pollEvery = const Duration(seconds: 2),
    Duration jobTimeout = const Duration(minutes: 5),
    Duration blockedTimeout = const Duration(minutes: 15),
  }) async {
    if (running) return;
    final wait = delay ?? (Duration d) => Future<void>.delayed(d);
    final uri = IppClient.parseAddress(settings.host);
    if (uri == null) {
      status.value = const PacedPrintStatus(PacedPrintPhase.failed,
          message: 'indirizzo della stampante non valido');
      return;
    }
    final ipp = client ?? IppClient(uri);
    _activeClient = ipp;
    _cancel = false;
    var sheet = 0;
    var total = 0;
    notifier?.begin();
    _set(const PacedPrintStatus(PacedPrintPhase.preparing), notifier);
    var title0 = 'Stampa a fogli';
    var text0 = '';
    try {
      final doc = PdfDocument.open(sheets);
      // in fronte/retro un foglio porta due facciate
      final perSheet = sides == 'one-sided' ? 1 : 2;
      total = (doc.pageCount + perSheet - 1) ~/ perSheet;
      if (total == 0) throw IppException('non c\'e\' niente da stampare');
      _log('Inizio: "$title", $total fogli, pausa ${settings.pauseSeconds} s, '
          'stampante ${settings.host}');
      var info = await ipp.printerInfo();
      _log('Stampante: ${info.model ?? info.name ?? settings.host}; stato '
          '${info.state}; motivi: ${info.stateReasons.join(', ')}; '
          'formati: ${info.formats.join(', ')}');
      final bool pdf;
      if (info.formats.isEmpty || info.supportsPdf) {
        pdf = true;
      } else if (info.supportsPwg || info.supportsJpeg) {
        pdf = false;
      } else {
        throw IppException('la stampante non accetta PDF ne\' JPEG '
            '(accetta: ${info.formats.join(', ')})');
      }
      for (var i = 0; i < total; i++) {
        sheet = i + 1;
        _checkCancelled();
        if (i > 0) info = await ipp.printerInfo();
        // Se la stampante e' ferma (carta inceppata, vassoio vuoto...) si
        // aspetta che si risolva prima di mandare il foglio.
        var waited = Duration.zero;
        var lastWhy = '';
        while (info.blockingReasons.isNotEmpty || info.acceptingJobs == false) {
          final why = info.blockingReasons.isNotEmpty
              ? info.blockingReasons.join(', ')
              : 'non accetta lavori';
          if (why != lastWhy) {
            _log('Foglio $sheet di $total: stampante ferma ($why), aspetto');
            lastWhy = why;
          }
          _set(
              PacedPrintStatus(PacedPrintPhase.waitingPrinter,
                  sheet: sheet, total: total, message: why),
              notifier);
          if (waited >= blockedTimeout) {
            throw IppException('la stampante e\' rimasta ferma ($why)');
          }
          await wait(const Duration(seconds: 5));
          waited += const Duration(seconds: 5);
          _checkCancelled();
          try {
            info = await ipp.printerInfo();
          } on IppException {
            // la stampante puo' non rispondere un momento: si riprova
          }
        }
        final Uint8List data;
        final String format;
        final facing = [
          for (var p = i * perSheet;
              p < (i + 1) * perSheet && p < doc.pageCount;
              p++)
            p,
        ];
        if (pdf) {
          data = doc.extractPages(facing);
          format = 'application/pdf';
        } else if (info.supportsPwg) {
          data = await renderPwg(doc, facing, info, sides: sides);
          format = 'image/pwg-raster';
        } else {
          if (perSheet > 1) {
            throw IppException('con il JPEG non si puo\' fare il fronte/retro');
          }
          data = await PdfPageExport.exportPage(doc.page(i),
              format: PdfRasterFormat.jpeg, dpi: 200, jpegQuality: 90);
          format = 'image/jpeg';
        }
        _set(
            PacedPrintStatus(PacedPrintPhase.printing,
                sheet: sheet, total: total),
            notifier);
        final jobId = await ipp.printJob(data,
            format: format,
            jobName: '$title ($sheet/$total)',
            sides: perSheet > 1 ? sides : null);
        _activeJob = jobId;
        _log('Foglio $sheet di $total mandato: lavoro $jobId '
            '($format, ${data.length} byte)');
        // Si aspetta che la stampante dica che il lavoro e' finito.
        var jobWait = Duration.zero;
        while (true) {
          _checkCancelled();
          IppJobInfo job;
          try {
            job = await ipp.jobInfo(jobId);
          } on IppException catch (e) {
            if (e.statusCode == 0x0406) {
              // lavoro non piu' in elenco: molte stampanti lo tolgono appena finito
              _log('Lavoro $jobId non piu\' in elenco: finito');
              break;
            }
            rethrow;
          }
          if (job.finished) {
            _log('Lavoro $jobId: ${job.stateName}'
                '${job.reasons.isEmpty ? '' : ' (${job.reasons.join(', ')})'}');
            if (job.state == 7 || job.state == 8) {
              throw IppException('la stampante ha ${job.stateName} il lavoro');
            }
            break;
          }
          if (jobWait >= jobTimeout) {
            _log('Lavoro $jobId ancora ${job.stateName} dopo '
                '${jobTimeout.inSeconds} s: vado avanti');
            break;
          }
          await wait(pollEvery);
          jobWait += pollEvery;
        }
        _activeJob = null;
        if (i < total - 1 && settings.pauseSeconds > 0) {
          for (var left = settings.pauseSeconds; left > 0; left--) {
            _checkCancelled();
            _set(
                PacedPrintStatus(PacedPrintPhase.pausing,
                    sheet: sheet, total: total, secondsLeft: left),
                notifier);
            await wait(const Duration(seconds: 1));
          }
        }
      }
      status.value = PacedPrintStatus(PacedPrintPhase.done, total: total);
      _log('Finita: $total fogli');
      title0 = 'Stampa finita';
      text0 = '$total fogli stampati';
    } on _Cancelled {
      status.value = PacedPrintStatus(PacedPrintPhase.cancelled,
          sheet: sheet, total: total);
      _log('Fermata al foglio $sheet di $total');
      title0 = 'Stampa fermata';
      text0 = 'Al foglio $sheet di $total';
    } catch (e, stack) {
      final message = e is IppException ? e.message : '$e';
      status.value = PacedPrintStatus(PacedPrintPhase.failed,
          sheet: sheet, total: total, message: message);
      AppLog.instance.error('Stampa a fogli',
          'Interrotta al foglio $sheet di $total: $message', stack);
      title0 = 'Stampa interrotta';
      text0 = 'Foglio $sheet di $total: $message';
    } finally {
      _activeJob = null;
      _activeClient = null;
      if (client == null) ipp.close();
      notifier?.end(title: title0, text: text0);
    }
  }
}
