import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'office_convert.dart' show kConvertitoreApkUrl;

class ConvertitoreException implements Exception {
  const ConvertitoreException(this.message, [this.details]);
  final String message;

  /// Dettaglio tecnico per il Log (fasi, motivo della chiusura).
  final String? details;

  @override
  String toString() => message;
}

const _canale = MethodChannel('dev.milanko.dartpdf/convertitore');

/// DartPDF Convertitore esiste solo per Android.
bool get convertitoreSupportato => Platform.isAndroid;

/// DartPDF Convertitore e' installato (solo Android).
Future<bool> convertitoreInstallato() async {
  if (!Platform.isAndroid) return false;
  try {
    return (await _canale.invokeMethod<bool>('installato')) == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Manda il file al convertitore e restituisce il PDF.
Future<Uint8List> convertiConConvertitore(Uint8List bytes, String nome) async {
  try {
    final pdf = await _canale
        .invokeMethod<Uint8List>('converti', {'bytes': bytes, 'nome': nome});
    if (pdf == null || pdf.isEmpty) {
      throw const ConvertitoreException(
          'Il convertitore non ha restituito il PDF');
    }
    return pdf;
  } on PlatformException catch (e) {
    throw ConvertitoreException(e.message ?? e.code, e.details?.toString());
  } on MissingPluginException {
    throw const ConvertitoreException('Convertitore non raggiungibile');
  }
}

/// Scarica l'APK del convertitore e apre l'installazione di Android.
Future<void> scaricaEInstallaConvertitore(
    {void Function(double? progress)? progress}) async {
  if (!Platform.isAndroid) {
    throw const ConvertitoreException(
        'DartPDF Convertitore e\' disponibile solo su Android');
  }
  final temporanea = await getTemporaryDirectory();
  // L'installazione accetta solo file in questa cartella (vedi MainActivity).
  final cartella = Directory('${temporanea.path}/updates');
  await cartella.create(recursive: true);
  final file = File('${cartella.path}/DartPDF-Convertitore.apk');
  final client = HttpClient();
  try {
    final richiesta = await client.getUrl(Uri.parse(kConvertitoreApkUrl));
    final risposta = await richiesta.close();
    if (risposta.statusCode != 200) {
      throw ConvertitoreException(
          'Download non riuscito (codice ${risposta.statusCode})');
    }
    final totale = risposta.contentLength;
    var letti = 0;
    final sink = file.openWrite();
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
  final permesso = await const MethodChannel('dev.milanko.dartpdf/update')
      .invokeMethod<bool>('installApk', {'path': file.path});
  if (permesso != true) {
    throw const ConvertitoreException(
        "Consenti a DartPDF di installare app nelle impostazioni di Android, poi riprova.");
  }
}
