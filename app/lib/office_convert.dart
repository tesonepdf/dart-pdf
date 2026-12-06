import 'dart:typed_data';

import 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart' as platform;
import 'office_to_pdf.dart';

export 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart'
    show ConvertitoreException;

/// Dove si scarica DartPDF Convertitore (stessa release dell'app).
const kConvertitoreApkUrl =
    'https://github.com/tesonepdf/dart-pdf/releases/download/convertitore-android-latest/DartPDF-Convertitore.apk';

const _wordExt = {'doc', 'docx', 'rtf'};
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

/// Converte un file Office in PDF.
///
/// Con DartPDF Convertitore installato lo usa (PDF uguale all'originale). Se
/// non c'e', per Word/RTF ripiega sul convertitore interno, che rifa' solo il
/// testo, e chiama [hint] una volta per suggerire l'installazione. Per Excel,
/// PowerPoint e OpenDocument il convertitore interno non basta: chiama
/// [askInstall], che propone l'installazione.
Future<Uint8List> officeToPdfBytes(
  Uint8List bytes,
  String name,
  String ext, {
  required Future<bool> Function() askInstall,
  required void Function() hint,
}) async {
  final isWord = _wordExt.contains(ext);
  final base = name.lastIndexOf('.') > 0
      ? name.substring(0, name.lastIndexOf('.'))
      : name;
  if (await platform.convertitoreInstallato()) {
    try {
      return await platform.convertiConConvertitore(bytes, '$base.$ext');
    } on platform.ConvertitoreException catch (e) {
      if (!isWord) throw OfficeConversionException(e.message);
      // Word: ripiego sul convertitore interno.
    }
  } else if (!isWord) {
    if (await askInstall()) {
      throw const OfficeConversionException(
          "Installa DartPDF Convertitore, poi apri di nuovo il file.");
    }
    throw const OfficeConversionException(
        'Per aprire questo file serve DartPDF Convertitore.');
  } else {
    hint();
  }
  return wordBytesToPdfAsync(bytes);
}

/// Scarica e installa DartPDF Convertitore (Android).
Future<void> scaricaEInstallaConvertitore(
        {void Function(double? progress)? progress}) =>
    platform.scaricaEInstallaConvertitore(progress: progress);
