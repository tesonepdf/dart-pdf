import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

class ConvertitoreException implements Exception {
  const ConvertitoreException(this.message, [this.details]);
  final String message;

  /// Dettaglio tecnico per il Log (fasi, motivo della chiusura).
  final String? details;

  @override
  String toString() => message;
}

const _canale = MethodChannel('dev.milanko.dartpdf/convertitore');

/// Dove si scarica il motore su Windows: zip di LibreOffice in una release.
const _kMotoreWindowsUrl =
    'https://github.com/tesonepdf/dart-pdf/releases/download/libreoffice-windows-x64/libreoffice-windows-x64.zip';

String? _cartellaMotore() {
  final locale = Platform.environment['LOCALAPPDATA'];
  return locale == null ? null : '$locale\\DartPDF\\libreoffice';
}

/// soffice.exe: prima il motore scaricato da DartPDF, poi un LibreOffice
/// gia' installato sul computer.
String? _soffice() {
  if (!Platform.isWindows) return null;
  final candidati = <String>[
    if (_cartellaMotore() case final c?) '$c\\program\\soffice.exe',
    for (final v in const ['ProgramFiles', 'ProgramFiles(x86)'])
      if (Platform.environment[v] case final pf?)
        '$pf\\LibreOffice\\program\\soffice.exe',
  ];
  for (final c in candidati) {
    if (File(c).existsSync()) return c;
  }
  return null;
}

/// Il motore si scarica a parte (solo Windows, e solo se non c'e' gia').
bool get motoreScaricabile => Platform.isWindows && _soffice() == null;

/// Scarica LibreOffice per Windows (circa 300 MB, una volta sola) e lo
/// estrae in %LOCALAPPDATA%\\DartPDF\\libreoffice.
Future<void> scaricaMotore({void Function(double? progress)? progress}) async {
  final cartella = _cartellaMotore();
  if (!Platform.isWindows || cartella == null) {
    throw const ConvertitoreException('Il motore si scarica solo su Windows');
  }
  final zip = File('${Directory.systemTemp.path}\\libreoffice-windows-x64.zip');
  final client = HttpClient();
  try {
    final richiesta = await client.getUrl(Uri.parse(_kMotoreWindowsUrl));
    final risposta = await richiesta.close();
    if (risposta.statusCode != 200) {
      throw ConvertitoreException(
          'Download non riuscito (codice ${risposta.statusCode})');
    }
    final totale = risposta.contentLength;
    var letti = 0;
    final sink = zip.openWrite();
    try {
      await for (final blocco in risposta) {
        sink.add(blocco);
        letti += blocco.length;
        progress?.call(totale > 0 ? letti / totale : null);
      }
    } finally {
      await sink.close();
    }
  } on SocketException catch (e) {
    throw ConvertitoreException('Rete non raggiungibile: ${e.message}');
  } finally {
    client.close();
  }
  progress?.call(null); // estrazione: avanzamento non misurabile
  try {
    final dir = Directory(cartella);
    if (dir.existsSync()) await dir.delete(recursive: true);
    await dir.parent.create(recursive: true);
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      'Expand-Archive -LiteralPath "${zip.path}" -DestinationPath "$cartella" -Force',
    ]);
    if (r.exitCode != 0 || _soffice() == null) {
      throw ConvertitoreException(
          'Estrazione non riuscita (codice ${r.exitCode})', '${r.stdout}\n${r.stderr}');
    }
  } finally {
    try {
      await zip.delete();
    } catch (_) {}
  }
}

/// LibreOffice e' dentro l'app (Android a 64 bit) o sul computer (Windows).
Future<bool> convertitoreDisponibile() async {
  if (Platform.isWindows) return _soffice() != null;
  if (!Platform.isAndroid) return false;
  try {
    return (await _canale.invokeMethod<bool>('disponibile')) == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Windows: lancia soffice.exe senza finestra e legge il PDF prodotto.
Future<Uint8List> _convertiWindows(Uint8List bytes, String nome) async {
  final soffice = _soffice();
  if (soffice == null) {
    throw const ConvertitoreException('LibreOffice non trovato');
  }
  final ext = nome.contains('.') ? nome.split('.').last.toLowerCase() : 'docx';
  final dir = await Directory.systemTemp.createTemp('dartpdf-conv-');
  try {
    final ingresso = File('${dir.path}\\documento.$ext');
    await ingresso.writeAsBytes(bytes);
    // Fogli di calcolo: ogni foglio su una pagina sola del PDF.
    final foglio = const {'xls', 'xlsx', 'ods', 'csv'}.contains(ext);
    final filtro = foglio
        ? 'pdf:calc_pdf_Export:{"SinglePageSheets":{"type":"boolean","value":"true"}}'
        : 'pdf';
    final processo = await Process.start(soffice, [
      '--headless',
      '--norestore',
      '--nolockcheck',
      '--nologo',
      '-env:UserInstallation=${Uri.directory('${dir.path}\\profilo', windows: true)}',
      '--convert-to',
      filtro,
      '--outdir',
      dir.path,
      ingresso.path,
    ]);
    final uscita = StringBuffer();
    processo.stdout.transform(systemEncoding.decoder).listen(uscita.write);
    processo.stderr.transform(systemEncoding.decoder).listen(uscita.write);
    final codice = await processo.exitCode.timeout(
      const Duration(minutes: 4),
      onTimeout: () {
        processo.kill();
        return -1;
      },
    );
    final pdf = File('${dir.path}\\documento.pdf');
    if (codice != 0 || !await pdf.exists()) {
      throw ConvertitoreException(
          'LibreOffice non ha prodotto il PDF (codice $codice)', uscita.toString());
    }
    return await pdf.readAsBytes();
  } finally {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

/// Manda il file alla conversione e restituisce il PDF.
Future<Uint8List> convertiConConvertitore(Uint8List bytes, String nome) async {
  if (Platform.isWindows) return _convertiWindows(bytes, nome);
  try {
    final pdf = await _canale
        .invokeMethod<Uint8List>('converti', {'bytes': bytes, 'nome': nome});
    if (pdf == null || pdf.isEmpty) {
      throw const ConvertitoreException('La conversione non ha restituito il PDF');
    }
    return pdf;
  } on PlatformException catch (e) {
    throw ConvertitoreException(e.message ?? e.code, e.details?.toString());
  } on MissingPluginException {
    throw const ConvertitoreException('Conversione non raggiungibile');
  }
}
