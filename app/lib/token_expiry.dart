import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// Le scadenze scritte dalla build: `NOME=AAAA-MM-GG,NOME=AAAA-MM-GG`.
const _scadenze = String.fromEnvironment('TOKEN_SCADENZE');

/// L'avviso parte questi giorni prima della scadenza.
const _anticipo = 7;

const _blocchi = {
  'FIRMA_TOKEN': 'l\'APK non esce più',
  'NOTE_LOG_TOKEN': 'gli errori delle build non arrivano in note',
};

const _chiaveMai = 'token_avviso_mai';
const _chiaveDopo = 'token_avviso_dopo';
const _chiaveLog = 'token_avviso_log';

String _data(DateTime d) => '${d.day.toString().padLeft(2, '0')}/'
    '${d.month.toString().padLeft(2, '0')}/${d.year}';

/// Avvisa se un token delle build sta per scadere o è scaduto.
Future<void> checkTokenExpiry(BuildContext context) async {
  if (_scadenze.isEmpty) return;
  // avviso e Log solo per chi ha sbloccato la funzione riservata, cioè ha
  // mostrato un token che legge dart-firma (vedi firma_sblocco.dart)
  final prefs = await SharedPreferences.getInstance();
  if (!(prefs.getBool('firma_sbloccata') ?? false)) return;
  final oggi = DateUtils.dateOnly(DateTime.now());
  final tutte = <String>[];
  final vicine = <String>[];
  for (final voce in _scadenze.split(',')) {
    final parti = voce.split('=');
    final scadenza = parti.length == 2 ? DateTime.tryParse(parti[1]) : null;
    if (scadenza == null) continue;
    final blocco = _blocchi[parti[0]] ?? 'le build si bloccano';
    final riga = '${parti[0]}: scade il ${_data(scadenza)}, poi $blocco';
    tutte.add(riga);
    if (scadenza.difference(oggi).inDays <= _anticipo) vicine.add(riga);
  }
  // l'elenco va nel Log una volta, e di nuovo quando cambia un token
  if (prefs.getString(_chiaveLog) != _scadenze) {
    AppLog.instance.info('Token', tutte.join('\n'));
    await prefs.setString(_chiaveLog, _scadenze);
  }
  if (vicine.isEmpty || prefs.getString(_chiaveMai) == _scadenze) return;
  final dopo = DateTime.tryParse(prefs.getString(_chiaveDopo) ?? '');
  if (dopo != null && DateTime.now().isBefore(dopo)) return;
  if (!context.mounted) return;
  AppLog.instance.info('Token', 'Avviso mostrato\n${vicine.join('\n')}');
  final scelta = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Token in scadenza'),
      content: Text(
          '${vicine.join('\n\n')}\n\nVuoi che te lo ricordi ancora?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Non mostrare più'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Ricordamelo'),
        ),
      ],
    ),
  );
  if (scelta == null || !context.mounted) return;
  if (!scelta) {
    await prefs.setString(_chiaveMai, _scadenze);
    AppLog.instance.info('Token', 'Scelta: non mostrare più');
    return;
  }
  final adesso = DateTime.now();
  final quando = await showDialog<DateTime>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Quando te lo ricordo?'),
      children: [
        for (final (testo, attesa) in const [
          ('Tra 1 ora', Duration(hours: 1)),
          ('Domani', Duration(days: 1)),
          ('Tra 3 giorni', Duration(days: 3)),
        ])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, adesso.add(attesa)),
            child: Text(testo),
          ),
        SimpleDialogOption(
          onPressed: () async {
            final giorno = await showDatePicker(
              context: context,
              initialDate: adesso.add(const Duration(days: 1)),
              firstDate: adesso,
              lastDate: adesso.add(const Duration(days: 365)),
            );
            if (giorno != null && context.mounted) {
              Navigator.pop(context, giorno);
            }
          },
          child: const Text('Scegli la data…'),
        ),
      ],
    ),
  );
  if (quando == null) return;
  await prefs.setString(_chiaveDopo, quando.toIso8601String());
  AppLog.instance.info('Token', 'Ricordamelo dal ${_data(quando)}');
}
