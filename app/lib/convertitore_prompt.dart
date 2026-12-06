import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'office_convert.dart';

bool _italiano(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'it';

/// Propone di installare DartPDF Convertitore. True se l'installazione e'
/// partita (poi l'utente riapre il file).
Future<bool> proponiConvertitore(BuildContext context) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  final it = _italiano(context);
  final installa = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(it ? 'Serve DartPDF Convertitore' : 'DartPDF Converter needed'),
      content: Text(it
          ? 'Per aprire file Word, Excel e PowerPoint serve DartPDF '
              "Convertitore, un'app a parte che li converte in PDF con "
              'LibreOffice sul telefono, senza internet. Peso circa 90 MB.'
          : 'To open Word, Excel and PowerPoint files DartPDF Converter is '
              'needed: a separate app that converts them to PDF with '
              'LibreOffice on the phone, offline. About 90 MB.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(it ? 'Annulla' : 'Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(it ? 'Scarica e installa' : 'Download and install'),
        ),
      ],
    ),
  );
  if (installa != true || !context.mounted) return false;

  return _scaricaConAvanzamento(
      context, it ? 'Scarico il convertitore…' : 'Downloading…');
}

/// Aggiorna DartPDF Convertitore da solo (e' piu' vecchio di quello
/// pubblicato). True se l'installazione e' partita.
Future<bool> aggiornaConvertitore(BuildContext context) {
  final it = _italiano(context);
  return _scaricaConAvanzamento(
      context, it ? 'Aggiorno il convertitore…' : 'Updating the converter…');
}

Future<bool> _scaricaConAvanzamento(BuildContext context, String titolo) async {
  final it = _italiano(context);
  final progresso = ValueNotifier<double?>(null);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(titolo),
      content: ValueListenableBuilder<double?>(
        valueListenable: progresso,
        builder: (context, value, _) => LinearProgressIndicator(value: value),
      ),
    ),
  );
  try {
    await scaricaEInstallaConvertitore(progress: (v) => progresso.value = v);
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(it ? 'Installazione non riuscita: $e' : 'Install failed: $e'),
      ));
    }
    return false;
  } finally {
    if (context.mounted) Navigator.of(context).pop();
    progresso.dispose();
  }
}
