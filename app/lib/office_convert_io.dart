import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'office_convert.dart' show kConvertitoreApkUrl, kConvertitoreVersioneUrl;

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

DateTime? _ultimoControllo;
bool _daAggiornare = false;

/// Il convertitore installato e' piu' vecchio di quello pubblicato. Guarda la
/// rete al massimo ogni 6 ore; senza rete o con un errore dice di no.
Future<bool> convertitoreDaAggiornare() async {
  final adesso = DateTime.now();
  final ultimo = _ultimoControllo;
  if (ultimo != null && adesso.difference(ultimo) < const Duration(hours: 6)) {
    return _daAggiornare;
  }
  _ultimoControllo = adesso;
  _daAggiornare = false;
  if (!Platform.isAndroid) return false;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final installata = await _canale.invokeMethod<int>('versione');
    if (installata == null || installata < 0) return false;
    final richiesta = await client.getUrl(Uri.parse(kConvertitoreVersioneUrl));
    final risposta = await richiesta.close().timeout(const Duration(seconds: 8));
    if (risposta.statusCode != 200) return false;
    final testo = await risposta
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 8));
    final pubblicata = int.tryParse(testo.trim());
    _daAggiornare = pubblicata != null && pubblicata > installata;
  } catch (_) {
    _daAggiornare = false;
  } finally {
    client.close();
  }
  return _daAggiornare;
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
  // Dopo l'installazione si ricontrolla subito la versione.
  _ultimoControllo = null;
  final permesso = await const MethodChannel('dev.milanko.dartpdf/update')
      .invokeMethod<bool>('installApk', {'path': file.path});
  if (permesso != true) {
    throw const ConvertitoreException(
        "Consenti a DartPDF di installare app nelle impostazioni di Android, poi riprova.");
  }
}
