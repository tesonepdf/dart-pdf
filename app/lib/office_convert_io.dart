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

/// LibreOffice e' dentro l'app (solo Android a 64 bit).
Future<bool> convertitoreDisponibile() async {
  if (!Platform.isAndroid) return false;
  try {
    return (await _canale.invokeMethod<bool>('disponibile')) == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Manda il file alla conversione e restituisce il PDF.
Future<Uint8List> convertiConConvertitore(Uint8List bytes, String nome) async {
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
