import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'ipp_client.dart';
import 'mdns_printers.dart';
import 'paced_print.dart';

/// Impostazioni -> "Stampa a fogli": per le stampanti che inceppano quando i
/// fogli escono di continuo. Si sceglie l'indirizzo della stampante in rete e
/// la pausa: la stampa manda un foglio alla volta, aspetta che la stampante
/// dica che e' finito e poi la pausa. Solo su Android e iPhone.
class PacedPrintSettingsSection extends StatefulWidget {
  const PacedPrintSettingsSection({super.key});

  @override
  State<PacedPrintSettingsSection> createState() =>
      _PacedPrintSettingsSectionState();
}

class _PacedPrintSettingsSectionState extends State<PacedPrintSettingsSection> {
  PacedPrintSettings _settings = const PacedPrintSettings();
  final _host = TextEditingController();
  bool _loaded = false;
  bool _testing = false;
  String? _testResult;

  @override
  void initState() {
    super.initState();
    PacedPrintSettings.load().then((value) {
      if (!mounted) return;
      setState(() {
        _settings = value;
        _host.text = value.host;
        _loaded = true;
      });
    });
  }

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  void _update(PacedPrintSettings value) {
    setState(() => _settings = value);
    value.save();
  }

  /// Cerca le stampanti in rete e mette indirizzo e nome da sola.
  Future<void> _search() async {
    setState(() {
      _testing = true;
      _testResult = 'Cerco la stampante in rete…';
    });
    final found = await discoverIppPrinters();
    FoundPrinter? pick;
    if (found.length == 1) {
      pick = found.first;
    } else if (found.length > 1 && mounted) {
      pick = await showPrinterChoiceDialog(context, found);
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (found.isEmpty) {
        _testResult = 'Non trovo nessuna stampante in rete. Controlla che '
            'telefono e stampante siano sulla stessa Wi-Fi.';
      } else if (pick != null) {
        _host.text = pick.address;
        _testResult = 'Trovata: ${pick.label}';
      } else {
        _testResult = null;
      }
    });
    if (pick != null) {
      _update(_settings.copyWith(host: pick.address, name: pick.name));
    }
  }

  Future<void> _test() async {
    final uri = IppClient.parseAddress(_host.text);
    if (uri == null) {
      setState(() => _testResult = 'Scrivi l\'indirizzo della stampante.');
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final client = IppClient(uri, timeout: const Duration(seconds: 8));
    try {
      final info = await client.printerInfo();
      final reasons = info.blockingReasons;
      final buffer = StringBuffer()
        ..writeln(info.model ?? info.name ?? 'Stampante trovata')
        ..writeln(reasons.isEmpty
            ? 'Pronta.'
            : 'Ferma: ${reasons.join(', ')}.')
        ..write(info.supportsPdf
            ? 'Accetta PDF: va bene.'
            : info.supportsJpeg
                ? 'Non accetta PDF: stampo i fogli come immagini.'
                : 'Tipi di file accettati: ${info.formats.join(', ')}');
      if (mounted) setState(() => _testResult = buffer.toString());
    } on IppException catch (e) {
      if (mounted) setState(() => _testResult = 'Non va: ${e.message}');
    } catch (e) {
      if (mounted) setState(() => _testResult = 'Non va: $e');
    } finally {
      client.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Le voci si vedono sempre: dove non si puo' usare (computer, web) restano
    // in grigio chiaro con il motivo.
    if (!PacedPrintSettings.platformSupported) {
      return const SwitchListTile(
        key: ValueKey('settings-paced-print-unavailable'),
        contentPadding: EdgeInsets.zero,
        secondary: Icon(Icons.print_outlined),
        title: Text('Stampa un foglio alla volta'),
        subtitle: Text('Disponibile solo su Android e iPhone.'),
        value: false,
        onChanged: null,
      );
    }
    if (!_loaded) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const ValueKey('settings-paced-print'),
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.print_outlined),
          title: const Text('Usa i fogli uno alla volta anche con "Stampa…"'),
          subtitle: const Text(
              'La voce Stampa e condividi > "Stampa a fogli…" funziona sempre '
              'e usa l\'indirizzo e la pausa scelti qui sotto.'),
          value: _settings.enabled,
          onChanged: (value) => _update(_settings.copyWith(enabled: value)),
        ),
        if (_settings.enabled) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('settings-paced-print-host'),
            controller: _host,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Indirizzo della stampante',
              helperText: 'Di solito si trova da sola: scrivilo a mano solo se '
                  'la ricerca non la trova',
            ),
            onChanged: (value) =>
                _update(_settings.copyWith(host: value.trim())),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(child: Text('Pausa tra un foglio e l\'altro')),
              DropdownButton<int>(
                key: const ValueKey('settings-paced-print-pause'),
                value: PacedPrintSettings.pauseChoices
                        .contains(_settings.pauseSeconds)
                    ? _settings.pauseSeconds
                    : 20,
                items: [
                  for (final s in PacedPrintSettings.pauseChoices)
                    DropdownMenuItem(value: s, child: Text('$s secondi')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    _update(_settings.copyWith(pauseSeconds: value));
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: const ValueKey('settings-paced-print-search'),
              onPressed: _testing ? null : _search,
              child: const Text('Cerca la stampante'),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: const ValueKey('settings-paced-print-test'),
              onPressed: _testing ? null : _test,
              child: Text(_testing ? 'Provo…' : 'Prova la stampante'),
            ),
          ),
          if (_testResult != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_testResult!),
            ),
        ],
        ValueListenableBuilder<PacedPrintStatus>(
          valueListenable: PacedPrint.instance.status,
          builder: (context, status, _) {
            if (status.phase == PacedPrintPhase.idle) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(status.text,
                        key: const ValueKey('settings-paced-print-status')),
                  ),
                  if (status.running)
                    TextButton(
                      key: const ValueKey('settings-paced-print-stop'),
                      onPressed: () => PacedPrint.instance.cancel(),
                      child: const Text('Ferma'),
                    ),
                ],
              ),
            );
          },
        ),
        if (defaultTargetPlatform == TargetPlatform.iOS)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
                'Su iPhone l\'app deve restare aperta finché i fogli non sono '
                'usciti.'),
          ),
      ],
    );
  }
}

/// La finestra che si apre la prima volta (o se l'indirizzo non va) da
/// "Stampa a fogli…": indirizzo della stampante e pausa tra i fogli. Torna le
/// impostazioni con quello che si e' scritto, o null se si annulla.
Future<PacedPrintSettings?> showPacedPrintSetupDialog(
  BuildContext context,
  PacedPrintSettings current, {
  String? note,
}) {
  final host = TextEditingController(text: current.host);
  var pause = PacedPrintSettings.pauseChoices.contains(current.pauseSeconds)
      ? current.pauseSeconds
      : 20;
  String? error;
  return showDialog<PacedPrintSettings>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void confirm() {
          if (IppClient.parseAddress(host.text) == null) {
            setState(() => error =
                'Scrivi l\'indirizzo della stampante, per esempio 192.168.1.57');
            return;
          }
          Navigator.of(context).pop(
              current.copyWith(host: host.text.trim(), pauseSeconds: pause));
        }

        return AlertDialog(
          key: const ValueKey('paced-print-setup'),
          title: const Text('Stampa a fogli'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(note),
                ),
              TextField(
                key: const ValueKey('paced-print-setup-host'),
                controller: host,
                autofocus: true,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Indirizzo della stampante',
                  helperText: 'Per esempio 192.168.1.57',
                  errorText: error,
                ),
                onSubmitted: (_) => confirm(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(child: Text('Pausa tra i fogli')),
                  DropdownButton<int>(
                    key: const ValueKey('paced-print-setup-pause'),
                    value: pause,
                    items: [
                      for (final s in PacedPrintSettings.pauseChoices)
                        DropdownMenuItem(value: s, child: Text('$s secondi')),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => pause = value);
                    },
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Annulla'),
            ),
            FilledButton(
              key: const ValueKey('paced-print-setup-ok'),
              onPressed: confirm,
              child: const Text('Continua'),
            ),
          ],
        );
      },
    ),
  );
}

/// Se in rete ci sono piu' stampanti: quale usare.
Future<FoundPrinter?> showPrinterChoiceDialog(
  BuildContext context,
  List<FoundPrinter> found,
) {
  return showDialog<FoundPrinter>(
    context: context,
    builder: (context) => SimpleDialog(
      key: const ValueKey('printer-choice'),
      title: const Text('Che stampante usi?'),
      children: [
        for (final printer in found)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(printer),
            child: Text(printer.label),
          ),
      ],
    ),
  );
}
