import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderObject;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

// SCATOLA NERA: registra nel Log cosa fa l'app e cosa tocca l'utente, in modo
// leggero. Registra: avvio, primo/secondo piano e chiusura, le pagine e le
// finestre aperte e chiuse, il NOME del pulsante toccato e l'ID del dispositivo.
// NON registra mai: coordinate dei tocchi, testo scritto nei campi, scorrimenti.
// Le tracce si raccolgono in memoria e si scrivono tutte insieme.

/// ID breve e leggibile del dispositivo, es. D-BSPEHL.
String nuovoIdDispositivo(math.Random random) {
  const lettere = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  final sei = List.generate(6, (_) => lettere[random.nextInt(lettere.length)]);
  return 'D-${sei.join()}';
}

/// Testo su una riga sola, al massimo [max] caratteri.
String pulisciEtichetta(String testo, {int max = 24}) {
  final s = testo.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length <= max ? s : s.substring(0, max);
}

/// Un dito appoggiato e sollevato subito, quasi fermo, e' un tocco. Il resto
/// (scorrimenti, pressioni lunghe) non si registra.
bool eUnTocco({required Duration durata, required double spostamento}) =>
    durata.inMilliseconds < 600 && spostamento < 18;

/// Nome di una rotta senza i parametri di tipo (es. MaterialPageRoute).
String nomeTipoRotta(Route<dynamic> route) {
  final nome = route.settings.name;
  if (nome != null && nome.isNotEmpty && nome != '/') return nome;
  return route.runtimeType.toString().replaceAll(RegExp(r'<.*>$'), '');
}

bool _eCliccabile(Widget w) =>
    w is ButtonStyleButton ||
    w is IconButton ||
    w is FloatingActionButton ||
    w is InkResponse ||
    w is Checkbox ||
    w is Switch ||
    w is Radio ||
    (w is GestureDetector &&
        (w.onTap != null || w.onTapUp != null || w.onTapDown != null));

/// Il primo testo o la prima icona sotto un elemento (profondita' e numero limitati).
String? _etichettaSotto(Element radice) {
  String? testo;
  String? icona;
  var visitati = 0;
  void visita(Element e, int profondita) {
    if (testo != null || profondita > 8 || visitati++ > 200) return;
    final w = e.widget;
    String? candidato;
    if (w is Text) {
      candidato = w.data ?? w.textSpan?.toPlainText();
    } else if (w is RichText) {
      candidato = w.text.toPlainText();
    } else if (w is Tooltip) {
      candidato = w.message;
    } else if (w is Icon) {
      final cp = w.icon?.codePoint;
      icona ??= w.semanticLabel ?? (cp == null ? null : 'icona ${cp.toRadixString(16)}');
    }
    if (candidato != null && candidato.trim().isNotEmpty) {
      testo = pulisciEtichetta(candidato);
      return;
    }
    e.visitChildren((c) => visita(c, profondita + 1));
  }

  visita(radice, 0);
  return testo ?? icona;
}

/// Il nome del pulsante toccato, partendo dagli oggetti sotto il dito (dal piu'
/// profondo). Null se non e' un pulsante; "(campo di testo)" se e' un campo di
/// testo: il contenuto non si legge mai.
String? nomeTocco(List<RenderObject> bersagli) {
  final radice = WidgetsBinding.instance.rootElement;
  if (radice == null) return null;
  for (final target in bersagli.take(3)) {
    Element? trovato;
    void cerca(Element e) {
      if (trovato != null) return;
      if (e is RenderObjectElement && identical(e.renderObject, target)) {
        trovato = e;
        return;
      }
      e.visitChildren(cerca);
    }

    cerca(radice);
    final partenza = trovato;
    if (partenza == null) continue;
    final nome = _nomeDaElemento(partenza);
    if (nome != null) return nome;
  }
  return null;
}

String? _nomeDaElemento(Element partenza) {
  var campoTesto = false;
  Element? cliccabile;
  void esamina(Element e) {
    final w = e.widget;
    if (w is EditableText || w is TextField) campoTesto = true;
    if (cliccabile == null && !campoTesto && _eCliccabile(w)) cliccabile = e;
  }

  esamina(partenza);
  partenza.visitAncestorElements((anc) {
    esamina(anc);
    return !campoTesto && cliccabile == null;
  });
  if (campoTesto) return '(campo di testo)';
  final el = cliccabile;
  if (el == null) return null;
  final w = el.widget;
  if (w is IconButton && (w.tooltip ?? '').isNotEmpty) {
    return pulisciEtichetta(w.tooltip!);
  }
  if (w is FloatingActionButton && (w.tooltip ?? '').isNotEmpty) {
    return pulisciEtichetta(w.tooltip!);
  }
  return _etichettaSotto(el) ?? 'pulsante senza nome';
}

/// Nome leggibile della schermata o finestra sotto una rotta (es. EditorScreen).
String? nomeSchermata(BuildContext contesto) {
  String? trovato;
  var visitati = 0;
  final modello = RegExp(r'(Screen|Page|Dialog|Sheet|Panel|Editor)$');
  void visita(Element e, int profondita) {
    if (trovato != null || profondita > 40 || visitati++ > 600) return;
    final tipo = e.widget.runtimeType.toString();
    if (modello.hasMatch(tipo)) {
      trovato = tipo.startsWith('_') ? tipo.substring(1) : tipo;
      return;
    }
    e.visitChildren((c) => visita(c, profondita + 1));
  }

  if (contesto is Element) contesto.visitChildren((c) => visita(c, 0));
  return trovato;
}

class _Premuto {
  _Premuto(this.inizio, this.ora);

  final Offset inizio;
  final DateTime ora;
  double spostamento = 0;
}

class ScatolaNera with WidgetsBindingObserver {
  ScatolaNera._();

  static final ScatolaNera instance = ScatolaNera._();

  static const _chiaveDispositivo = 'dart_pdf_editor_app.device_id_v1';
  static const _ritardoScrittura = Duration(seconds: 4);

  final List<AppLogEntry> _buffer = [];
  final Map<int, _Premuto> _premuti = {};
  Timer? _timer;
  bool _installata = false;
  String _ultimoTocco = '';
  DateTime _ultimoToccoOra = DateTime.fromMillisecondsSinceEpoch(0);

  /// Crea (o rilegge) l'ID del dispositivo e aggancia ciclo di vita e tocchi.
  Future<void> install() async {
    if (_installata) return;
    _installata = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      var id = prefs.getString(_chiaveDispositivo);
      if (id == null || id.isEmpty) {
        id = nuovoIdDispositivo(math.Random.secure());
        await prefs.setString(_chiaveDispositivo, id);
      }
      AppLog.instance.deviceId = id;
    } catch (_) {
      AppLog.instance.deviceId = 'D-SCONOSCIUTO';
    }
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_alPuntatore);
    traccia('Ciclo di vita', 'Avvio app (nuova sessione)');
  }

  /// Aggiunge una traccia; si scrive nel Log dopo pochi secondi, tutte insieme.
  void traccia(String categoria, String testo) {
    _buffer.add(AppLogEntry(
      time: DateTime.now(),
      level: AppLogLevel.info,
      context: 'Traccia · $categoria',
      message: testo,
      device: AppLog.instance.deviceId,
    ));
    _timer ??= Timer(_ritardoScrittura, svuota);
  }

  /// Scrive subito nel Log le tracce in attesa.
  void svuota() {
    _timer?.cancel();
    _timer = null;
    if (_buffer.isEmpty) return;
    final voci = List<AppLogEntry>.of(_buffer);
    _buffer.clear();
    AppLog.instance.addBatch(voci);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final testo = switch (state) {
      AppLifecycleState.resumed => 'App in primo piano',
      AppLifecycleState.inactive => 'App inattiva (sistema o finestra in primo piano)',
      AppLifecycleState.hidden => 'App nascosta',
      AppLifecycleState.paused => 'App in secondo piano',
      AppLifecycleState.detached => 'App in chiusura',
    };
    traccia('Ciclo di vita', testo);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      svuota();
    }
  }

  void _alPuntatore(PointerEvent e) {
    if (e is PointerDownEvent) {
      _premuti[e.pointer] = _Premuto(e.position, DateTime.now());
    } else if (e is PointerMoveEvent) {
      final p = _premuti[e.pointer];
      if (p != null) {
        p.spostamento =
            math.max(p.spostamento, (e.position - p.inizio).distance);
      }
    } else if (e is PointerCancelEvent) {
      _premuti.remove(e.pointer);
    } else if (e is PointerUpEvent) {
      final p = _premuti.remove(e.pointer);
      if (p == null) return;
      final tocco = eUnTocco(
        durata: DateTime.now().difference(p.ora),
        spostamento: p.spostamento,
      );
      if (!tocco) return;
      try {
        _registraTocco(e.position, e.viewId);
      } catch (_) {
        // La scatola nera non deve mai disturbare l'app.
      }
    }
  }

  void _registraTocco(Offset posizione, int viewId) {
    final risultato = HitTestResult();
    WidgetsBinding.instance.hitTestInView(risultato, posizione, viewId);
    final bersagli = <RenderObject>[
      for (final voce in risultato.path)
        if (voce.target is RenderObject) voce.target as RenderObject,
    ];
    if (bersagli.isEmpty) return;
    final nome = nomeTocco(bersagli);
    if (nome == null) return;
    final adesso = DateTime.now();
    if (nome == _ultimoTocco &&
        adesso.difference(_ultimoToccoOra).inMilliseconds < 400) {
      return;
    }
    _ultimoTocco = nome;
    _ultimoToccoOra = adesso;
    traccia('Tocco', nome);
  }
}

/// Registra le pagine e le finestre che si aprono e si chiudono.
class ScatolaNeraNavigatorObserver extends NavigatorObserver {
  static final Expando<String> _nomi = Expando<String>('nomi rotte');

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _aperta(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _chiusa(oldRoute);
    if (newRoute != null) _aperta(newRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _chiusa(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _chiusa(route);

  void _aperta(Route<dynamic> route) {
    final base = nomeTipoRotta(route);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final contesto = route is ModalRoute ? route.subtreeContext : null;
      final schermata = contesto == null ? null : nomeSchermata(contesto);
      final nome = schermata == null || schermata == base
          ? base
          : '$schermata ($base)';
      _nomi[route] = nome;
      ScatolaNera.instance.traccia('Pagina', '$nome aperta');
    });
  }

  void _chiusa(Route<dynamic> route) {
    final nome = _nomi[route] ?? nomeTipoRotta(route);
    ScatolaNera.instance.traccia('Pagina', '$nome chiusa');
  }
}
