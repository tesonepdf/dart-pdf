import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'office_convert.dart';

bool _suggerimentoMostrato = false;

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
          ? 'Per aprire file Excel, PowerPoint e per avere i file Word identici '
              "all'originale serve DartPDF Convertitore, un'app a parte che "
              'converte sul telefono, senza internet. Peso circa 90 MB.'
          : 'To open Excel and PowerPoint files, and to get Word files exactly '
              'as in the original, DartPDF Converter is needed: a separate app '
              'that converts on the phone, offline. About 90 MB.'),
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

  final progresso = ValueNotifier<double?>(null);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(it ? 'Scarico il convertitore…' : 'Downloading…'),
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

/// Una volta per sessione: un file Word si e' aperto col convertitore interno
/// (solo testo); suggerisce di installare quello vero.
void suggerisciConvertitore(BuildContext context) {
  if (_suggerimentoMostrato || kIsWeb) return;
  if (defaultTargetPlatform != TargetPlatform.android) return;
  _suggerimentoMostrato = true;
  final it = _italiano(context);
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
    duration: const Duration(seconds: 8),
    content: Text(it
        ? "Aperto con il convertitore semplice: solo testo. Per averlo identico a Word installa DartPDF Convertitore."
        : 'Opened with the basic converter: text only. Install DartPDF Converter for an exact copy.'),
    action: SnackBarAction(
      label: it ? 'Installa' : 'Install',
      onPressed: () => proponiConvertitore(context),
    ),
  ));
}
