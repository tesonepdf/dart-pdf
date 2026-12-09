import 'dart:typed_data';

import 'app_log.dart';
import 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart' as platform;
import 'office_to_pdf.dart';

export 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart'
    show ConvertitoreException;

const _wordExt = {'doc', 'docx', 'rtf'};
const _excelExt = {'xls', 'xlsx', 'csv'};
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

/// Convertitore interno (Word, RTF, Excel) con controllo contro l'originale:
/// il risultato va nel Log, e se non rispecchia il file come errore (cosi'
/// arriva anche con l'invio automatico).
Future<Uint8List> _internal(Uint8List bytes, String name, String ext) async {
  final r = _excelExt.contains(ext)
      ? await excelBytesToPdfAsync(bytes)
      : await wordBytesToPdfAsync(bytes);
  final rep = r.report;
  final msg = '$name ($ext, ${bytes.length ~/ 1024} KB): controllo ${rep.summary}'
      '${rep.notes.isEmpty ? '' : '; ${rep.notes.join('; ')}'}';
  if (rep.reliable) {
    AppLog.instance.info('Conversione documento', 'Convertitore semplice. $msg');
  } else {
    AppLog.instance.error('Conversione documento',
        'Convertitore semplice: il PDF non rispecchia il file. $msg');
  }
  return r.pdf;
}

/// Converte un file Office in PDF.
///
/// Dove c'e' LibreOffice (Android, Windows) usa solo quello: il PDF e' uguale
/// all'originale e un foglio Excel sta su una pagina sola. Su Windows, se
/// LibreOffice non c'e', propone di scaricarlo con [askEngine] (una volta
/// sola). Dove non c'e' (app web, iPhone, Mac) per Word, RTF ed Excel ripiega
/// sul convertitore interno (Word: testo e impaginazione; Excel: solo i valori
/// delle celle); PowerPoint e OpenDocument senza LibreOffice non si convertono.
Future<Uint8List> officeToPdfBytes(
  Uint8List bytes,
  String name,
  String ext, {
  Future<bool> Function(bool isWord)? askEngine,
}) async {
  var disponibile = await platform.convertitoreDisponibile();
  if (!disponibile && platform.motoreScaricabile && askEngine != null) {
    if (await askEngine(_wordExt.contains(ext))) {
      disponibile = await platform.convertitoreDisponibile();
    }
  }
  if (!disponibile) {
    if (_wordExt.contains(ext) || _excelExt.contains(ext)) {
      return _internal(bytes, name, ext);
    }
    throw const OfficeConversionException(
        'I file PowerPoint e OpenDocument si convertono con LibreOffice, '
        'disponibile su Android e Windows.');
  }
  final base = name.lastIndexOf('.') > 0
      ? name.substring(0, name.lastIndexOf('.'))
      : name;
  try {
    return await platform.convertiConConvertitore(bytes, '$base.$ext');
  } on platform.ConvertitoreException catch (e) {
    // Nel Log (e quindi nell'invio automatico degli errori): quale file, e
    // se la conversione e' morta, in che fase e perche'.
    AppLog.instance.error(
      'Conversione documento',
      '$name ($ext, ${bytes.length ~/ 1024} KB): ${e.message}'
      '${e.details == null ? '' : '\n${e.details}'}',
    );
    throw OfficeConversionException(e.message);
  }
}

/// Scarica il motore di conversione (solo Windows).
Future<void> scaricaMotore({void Function(double? progress)? progress}) =>
    platform.scaricaMotore(progress: progress);
