import 'package:material_ui/material_ui.dart';

import 'office_convert.dart';

bool _rifiutatoInSessione = false;

bool _italiano(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'it';

/// Su Windows, senza LibreOffice: propone di scaricarlo (circa 300 MB, una
/// volta sola). True se e' stato scaricato. Per i file Word si puo' scegliere
/// il convertitore semplice, e la scelta vale fino alla chiusura dell'app.
Future<bool> proponiMotore(BuildContext context, bool isWord) async {
  if (isWord && _rifiutatoInSessione) return false;
  final it = _italiano(context);
  final scarica = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(it ? 'Serve LibreOffice' : 'LibreOffice needed'),
      content: Text(it
          ? 'Per convertire Word, Excel e PowerPoint in PDF identici '
              "all'originale DartPDF usa LibreOffice. Si scarica una volta "
              'sola (circa 300 MB).'
          : 'To convert Word, Excel and PowerPoint to PDF exactly as the '
              'original DartPDF uses LibreOffice. One-time download (about '
              '300 MB).'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(isWord
              ? (it ? 'Usa quello semplice' : 'Use the basic one')
              : (it ? 'Annulla' : 'Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(it ? 'Scarica' : 'Download'),
        ),
      ],
    ),
  );
  if (scarica != true) {
    if (isWord) _rifiutatoInSessione = true;
    return false;
  }
  if (!context.mounted) return false;

  final progresso = ValueNotifier<double?>(null);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(it ? 'Scarico LibreOffice…' : 'Downloading LibreOffice…'),
      content: ValueListenableBuilder<double?>(
        valueListenable: progresso,
        builder: (context, value, _) => LinearProgressIndicator(value: value),
      ),
    ),
  );
  try {
    await scaricaMotore(progress: (v) => progresso.value = v);
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(it ? 'Download non riuscito: $e' : 'Download failed: $e'),
      ));
    }
    return false;
  } finally {
    if (context.mounted) Navigator.of(context).pop();
    progresso.dispose();
  }
}
