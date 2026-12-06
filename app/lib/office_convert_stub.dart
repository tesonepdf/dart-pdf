import 'dart:typed_data';

class ConvertitoreException implements Exception {
  const ConvertitoreException(this.message, [this.details]);
  final String message;

  /// Dettaglio tecnico per il Log (fasi, motivo della chiusura).
  final String? details;

  @override
  String toString() => message;
}

/// DartPDF Convertitore esiste solo per Android.
bool get convertitoreSupportato => false;

Future<bool> convertitoreInstallato() async => false;

Future<bool> convertitoreDaAggiornare() async => false;

Future<Uint8List> convertiConConvertitore(Uint8List bytes, String nome) =>
    throw const ConvertitoreException('DartPDF Convertitore non e\' disponibile qui');

Future<void> scaricaEInstallaConvertitore(
        {void Function(double? progress)? progress}) =>
    throw const ConvertitoreException(
        'DartPDF Convertitore e\' disponibile solo su Android');
