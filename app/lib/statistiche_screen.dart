import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'log_upload.dart';

const _progetto = 'dart-pdf';
const _percorso =
    '/repos/note1977/note/contents/$_progetto/statistiche/storico.json';

/// Apre le Statistiche GitHub a schermo intero (Impostazioni > Log e problemi).
Future<void> showStatistiche(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (context) => const StatisticheScreen(),
      ),
    );

enum _Stato { idle, carico, ok, negato, errore }

class _Punto {
  const _Punto(this.etichetta, this.y);
  final String etichetta;
  final num y;
}

/// Stelle, visualizzazioni e cloni del repo, letti dal repo privato
/// note1977/note con lo stesso token gia' usato per il Log. Il token resta sul
/// dispositivo; se GitHub lo rifiuta si dimentica e se ne chiede un altro.
class StatisticheScreen extends StatefulWidget {
  const StatisticheScreen({super.key});

  @override
  State<StatisticheScreen> createState() => _StatisticheScreenState();
}

class _StatisticheScreenState extends State<StatisticheScreen> {
  final _campo = TextEditingController();
  _Stato _stato = _Stato.carico;
  Map<String, dynamic>? _dati;

  @override
  void initState() {
    super.initState();
    _carica();
  }

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  Future<void> _carica() async {
    final token = await savedLogToken();
    if (token == null) {
      if (mounted) setState(() => _stato = _Stato.idle);
      return;
    }
    if (mounted) setState(() => _stato = _Stato.carico);
    try {
      final r = await http.get(Uri.https('api.github.com', _percorso), headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github.raw+json',
      });
      if (!mounted) return;
      if (r.statusCode == 200) {
        final corpo = jsonDecode(utf8.decode(r.bodyBytes));
        if (corpo is Map<String, dynamic>) {
          setState(() {
            _dati = corpo;
            _stato = _Stato.ok;
          });
          return;
        }
        setState(() => _stato = _Stato.errore);
      } else if (r.statusCode == 401 ||
          r.statusCode == 403 ||
          r.statusCode == 404) {
        await saveLogToken(null);
        if (mounted) setState(() => _stato = _Stato.negato);
      } else {
        setState(() => _stato = _Stato.errore);
      }
    } catch (_) {
      if (mounted) setState(() => _stato = _Stato.errore);
    }
  }

  Future<void> _accedi() async {
    final t = _campo.text.trim();
    if (t.isEmpty) return;
    await saveLogToken(t);
    _campo.clear();
    await _carica();
  }

  Future<void> _esci() async {
    await saveLogToken(null);
    if (mounted) {
      setState(() {
        _dati = null;
        _stato = _Stato.idle;
      });
    }
  }

  List<_Punto> _serieGiorni(String campo) {
    final g = _dati?['giornaliero'];
    if (g is! Map) return const [];
    final giorni = g.keys.map((e) => e.toString()).toList()..sort();
    final out = <_Punto>[];
    for (final d in giorni) {
      final v = g[d];
      if (v is Map && v[campo] is num) {
        out.add(_Punto(_breve(d), v[campo] as num));
      }
    }
    return out;
  }

  List<_Punto> _serieStelle() {
    final s = _dati?['stelle'];
    if (s is! Map) return const [];
    final giorni = s.keys.map((e) => e.toString()).toList()..sort();
    return [
      for (final d in giorni)
        if (s[d] is num) _Punto(_breve(d), s[d] as num),
    ];
  }

  // 2026-12-03 -> 03/12
  static String _breve(String d) {
    final p = d.split('-');
    return p.length == 3 ? '${p[2]}/${p[1]}' : d;
  }

  Map<String, dynamic>? get _ultima {
    final r = _dati?['rilevazioni'];
    if (r is List && r.isNotEmpty && r.last is Map) {
      return Map<String, dynamic>.from(r.last as Map);
    }
    return null;
  }

  String _n(Object? v) => v is num ? '$v' : 'n.d.';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Statistiche GitHub'),
        actions: [
          if (_stato == _Stato.ok)
            IconButton(
              tooltip: 'Aggiorna',
              icon: const Icon(Icons.refresh),
              onPressed: _carica,
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: _corpo(context),
        ),
      ),
    );
  }

  List<Widget> _corpo(BuildContext context) {
    switch (_stato) {
      case _Stato.carico:
        return const [Center(child: CircularProgressIndicator())];
      case _Stato.idle:
        return [
          const Text(
              'Statistiche riservate: le vede solo chi ha accesso a note1977.'),
          const SizedBox(height: 12),
          TextField(
            controller: _campo,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Token di sola lettura',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _accedi(),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _accedi, child: const Text('Accedi')),
        ];
      case _Stato.negato:
      case _Stato.errore:
        return [
          Text(
            _stato == _Stato.negato
                ? 'Accesso negato o dati non disponibili: token non valido, '
                    'scaduto o senza permesso su note1977.'
                : 'Impossibile leggere le statistiche (rete o GitHub non '
                    'raggiungibili).',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 12),
          if (_stato == _Stato.errore)
            FilledButton(onPressed: _carica, child: const Text('Riprova')),
          OutlinedButton(onPressed: _esci, child: const Text('Rimuovi token')),
        ];
      case _Stato.ok:
        final ril = _ultima;
        final fin = ril?['finestra_14_giorni'] is Map
            ? Map<String, dynamic>.from(ril!['finestra_14_giorni'] as Map)
            : <String, dynamic>{};
        return [
          Row(children: [
            _cella('Stelle', _n(ril?['stelle']),
                ril?['fork'] is num ? '${ril!['fork']} fork' : ''),
            _cella('Visualizz.', _n(fin['visualizzazioni']),
                fin['visitatori_unici'] is num
                    ? '${fin['visitatori_unici']} unici · 14 gg'
                    : ''),
            _cella('Cloni', _n(fin['cloni']),
                fin['clonatori_unici'] is num
                    ? '${fin['clonatori_unici']} unici · 14 gg'
                    : ''),
          ]),
          const SizedBox(height: 12),
          _grafico(context, 'Stelle', _serieStelle(), Colors.amber),
          _grafico(context, 'Visualizzazioni al giorno',
              _serieGiorni('visualizzazioni'), Colors.blue),
          _grafico(
              context, 'Cloni al giorno', _serieGiorni('cloni'), Colors.green),
          _tabella('Pagine più visitate', ril?['pagine_piu_visitate'],
              'percorso'),
          _tabella('Provenienza delle visite', ril?['provenienza'], 'sito'),
          const SizedBox(height: 8),
          OutlinedButton(
              onPressed: _esci, child: const Text('Esci dalle statistiche')),
        ];
    }
  }

  Widget _cella(String titolo, String valore, String sotto) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            child: Column(children: [
              Text(titolo.toUpperCase(),
                  style: Theme.of(context).textTheme.labelSmall),
              const SizedBox(height: 4),
              Text(valore,
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.bold)),
              if (sotto.isNotEmpty)
                Text(sotto,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall),
            ]),
          ),
        ),
      );

  Widget _grafico(
      BuildContext context, String titolo, List<_Punto> serie, Color colore) {
    final recenti =
        serie.length > 14 ? serie.sublist(serie.length - 14) : serie;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titolo.toUpperCase(),
              style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 8),
          if (recenti.length < 2)
            const Text('Dati non ancora sufficienti.')
          else
            SizedBox(
              height: 120,
              width: double.infinity,
              child: CustomPaint(
                painter: _LineaPainter(
                  recenti,
                  colore,
                  Theme.of(context).textTheme.labelSmall?.color ??
                      Colors.grey,
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _tabella(String titolo, Object? righe, String chiave) {
    final lista = righe is List ? righe.whereType<Map>().take(5).toList() : [];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titolo.toUpperCase(),
              style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 6),
          if (lista.isEmpty) const Text('Nessun dato.'),
          for (final r in lista)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(
                    child: Text('${r[chiave] ?? ''}',
                        overflow: TextOverflow.ellipsis)),
                Text('${r['visualizzazioni'] ?? '-'} · '
                    '${r['visitatori_unici'] ?? '-'} unici'),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _LineaPainter extends CustomPainter {
  _LineaPainter(this.punti, this.colore, this.testo);

  final List<_Punto> punti;
  final Color colore;
  final Color testo;

  @override
  void paint(Canvas canvas, Size size) {
    const margineSotto = 16.0;
    final alto = size.height - margineSotto;
    final ys = punti.map((p) => p.y.toDouble());
    var minY = ys.reduce((a, b) => a < b ? a : b);
    var maxY = ys.reduce((a, b) => a > b ? a : b);
    if (minY == maxY) {
      minY -= 1;
      maxY += 1;
    }
    Offset pos(int i) => Offset(
          size.width * i / (punti.length - 1),
          alto - (punti[i].y.toDouble() - minY) / (maxY - minY) * alto,
        );

    final linea = Paint()
      ..color = colore
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final percorso = Path()..moveTo(pos(0).dx, pos(0).dy);
    for (var i = 1; i < punti.length; i++) {
      percorso.lineTo(pos(i).dx, pos(i).dy);
    }
    canvas.drawPath(percorso, linea);
    final pallino = Paint()..color = colore;
    for (var i = 0; i < punti.length; i++) {
      canvas.drawCircle(pos(i), 3, pallino);
    }

    void scrivi(String t, Offset o, {bool destra = false}) {
      final tp = TextPainter(
        text: TextSpan(text: t, style: TextStyle(fontSize: 10, color: testo)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, destra ? Offset(o.dx - tp.width, o.dy) : o);
    }

    scrivi(punti.first.etichetta, Offset(0, size.height - 12));
    scrivi(punti.last.etichetta, Offset(size.width, size.height - 12),
        destra: true);
    scrivi('${punti.last.y}', Offset(size.width, pos(punti.length - 1).dy - 14),
        destra: true);
  }

  @override
  bool shouldRepaint(_LineaPainter old) =>
      !listEquals(old.punti.map((p) => p.y).toList(),
          punti.map((p) => p.y).toList()) ||
      old.colore != colore;
}
