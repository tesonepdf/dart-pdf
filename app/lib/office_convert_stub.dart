import 'dart:typed_data';

class ConvertitoreException implements Exception {
  const ConvertitoreException(this.message, [this.details]);
  final String message;

  /// Dettaglio tecnico per il Log (fasi, motivo della chiusura).
  final String? details;

  @override
  String toString() => message;
}

/// La conversione con LibreOffice esiste solo su Android.
Future<bool> convertitoreDisponibile() async => false;

Future<Uint8List> convertiConConvertitore(Uint8List bytes, String nome) =>
    throw const ConvertitoreException(
        'La conversione non e\' disponibile su questa piattaforma');

/// Il motore di conversione (LibreOffice) si scarica a parte solo su Windows.
bool get motoreScaricabile => false;

Future<void> scaricaMotore({void Function(double? progress)? progress}) =>
    throw const ConvertitoreException('Il motore non si scarica su questa piattaforma');
