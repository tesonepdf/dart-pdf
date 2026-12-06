import 'dart:typed_data';

import 'app_log.dart';
import 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart' as platform;
import 'office_to_pdf.dart';

export 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart'
    show ConvertitoreException, convertitoreSupportato;

/// Dove si scarica DartPDF Convertitore (stessa release dell'app).
const kConvertitoreApkUrl =
    'https://github.com/tesonepdf/dart-pdf/releases/download/convertitore-android-latest/DartPDF-Convertitore.apk';

const _officeExt = {
  'doc', 'docx', 'rtf', 'odt', //
  'xls', 'xlsx', 'ods', 'csv', //
  'ppt', 'pptx', 'odp', //
};

String _extOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// Nome di un file Word, Excel, PowerPoint o OpenDocument.
bool isOfficeFileName(String name) => _officeExt.contains(_extOf(name));

/// L'estensione Office di un file (dal nome, o dal contenuto se il nome non
/// la dice), oppure null se non e' un file Office.
String? officeExtensionOf(Uint8List bytes, String name) {
  final e = _extOf(name);
  if (_officeExt.contains(e)) return e;
  final word = sniffWord(bytes);
  if (word != null) {
    return switch (word) {
      WordKind.docx => 'docx',
      WordKind.doc => 'doc',
      WordKind.rtf => 'rtf',
    };
  }
  return sniffOfficeZip(bytes);
}

/// Il file non si puo' convertire.
class OfficeConversionException implements Exception {
  const OfficeConversionException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Converte un file Office in PDF con DartPDF Convertitore (LibreOffice):
/// il PDF e' uguale all'originale e un foglio Excel sta su una pagina sola.
/// Non c'e' un convertitore di ripiego: senza l'app propone di installarla
/// con [askInstall]; se e' vecchio lo aggiorna con [update].
Future<Uint8List> officeToPdfBytes(
  Uint8List bytes,
  String name,
  String ext, {
  required Future<bool> Function() askInstall,
  required Future<bool> Function() update,
}) async {
  if (!platform.convertitoreSupportato) {
    throw const OfficeConversionException(
        'I file Word, Excel e PowerPoint si convertono con DartPDF '
        'Convertitore, disponibile per ora solo su Android.');
  }
  if (!await platform.convertitoreInstallato()) {
    if (await askInstall()) {
      throw const OfficeConversionException(
          'Installa DartPDF Convertitore, poi apri di nuovo il file.');
    }
    throw const OfficeConversionException(
        'Per aprire questo file serve DartPDF Convertitore.');
  }
  // Convertitore vecchio: si aggiorna da solo prima di usarlo. Se
  // l'aggiornamento non parte (rete, permesso) si usa quello che c'e'.
  if (await platform.convertitoreDaAggiornare() && await update()) {
    throw const OfficeConversionException(
        'Convertitore aggiornato: dopo l\'installazione apri di nuovo il file.');
  }
  final base = name.lastIndexOf('.') > 0
      ? name.substring(0, name.lastIndexOf('.'))
      : name;
  try {
    return await platform.convertiConConvertitore(bytes, '$base.$ext');
  } on platform.ConvertitoreException catch (e) {
    // Nel Log (e quindi nell'invio automatico degli errori): quale file, e
    // se il convertitore e' morto, in che fase e perche'.
    AppLog.instance.error(
      'Conversione documento',
      '$name ($ext, ${bytes.length ~/ 1024} KB): ${e.message}'
      '${e.details == null ? '' : '\n${e.details}'}',
    );
    throw OfficeConversionException(e.message);
  }
}

/// Numero di versione pubblicato: la CI lo scrive accanto all'APK.
const kConvertitoreVersioneUrl =
    'https://github.com/tesonepdf/dart-pdf/releases/download/convertitore-android-latest/convertitore-versione.txt';

/// Scarica e installa DartPDF Convertitore (Android).
Future<void> scaricaEInstallaConvertitore(
        {void Function(double? progress)? progress}) =>
    platform.scaricaEInstallaConvertitore(progress: progress);
