import 'dart:typed_data';

import 'app_log.dart';
import 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart' as platform;
import 'office_to_pdf.dart';

export 'office_convert_stub.dart'
    if (dart.library.io) 'office_convert_io.dart'
    show ConvertitoreException;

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

/// Converte un file Office in PDF con LibreOffice, dentro l'app (in un
/// processo a parte): il PDF e' uguale all'originale e un foglio Excel sta
/// su una pagina sola. Non c'e' un convertitore di ripiego.
Future<Uint8List> officeToPdfBytes(
    Uint8List bytes, String name, String ext) async {
  if (!await platform.convertitoreDisponibile()) {
    throw const OfficeConversionException(
        'La conversione di file Word, Excel e PowerPoint e\' disponibile '
        'per ora solo su Android (telefoni a 64 bit).');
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
