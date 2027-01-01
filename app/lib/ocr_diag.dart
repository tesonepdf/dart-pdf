import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';
import 'log_upload.dart';
import 'ocr_background.dart';

/// Log dedicato all'OCR: un segno a ogni passo e uno ogni 10 secondi, salvati
/// subito nel telefono. Dice dove e perché una scansione si ferma: un buco
/// negli orari è il telefono che congela l'app, lo stesso passo ripetuto è un
/// passo bloccato, un elenco senza «FINE» è l'app chiusa.
abstract final class OcrDiag {
  static const _key = 'ocr_diag';
  static const _max = 400;

  static List<String> _righe = [];
  static String _passo = '';
  static final _tempo = Stopwatch();
  static Timer? _battito;
  static _Osserva? _osserva;
  static SharedPreferences? _prefs;
  static int _battiti = 0;

  static bool get _attivo => _battito != null;

  static Future<void> inizio(String testo) async {
    _battito?.cancel();
    _battito = Timer.periodic(const Duration(seconds: 10), (_) {
      _scrivi('in corso: $_passo');
      // ogni minuto parte una copia: arriva anche se poi l'app muore
      if (++_battiti % 6 == 0) unawaited(_invia());
    });
    _battiti = 0;
    _tempo
      ..reset()
      ..start();
    final prima = <String>[];
    try {
      _prefs = await SharedPreferences.getInstance();
      prima.addAll(_prefs!.getStringList(_key) ?? const []);
    } catch (_) {}
    // l'elenco di prima senza FINE è una scansione morta: resta in testa
    _righe = prima.isNotEmpty && !prima.last.contains('FINE') ? prima : [];
    if (_osserva == null) {
      _osserva = _Osserva();
      WidgetsBinding.instance.addObserver(_osserva!);
    }
    _passo = 'preparazione';
    _scrivi('INIZIO $testo');
    unawaited(_invia());
  }

  /// Il passo che sta per cominciare.
  static void passo(String testo) {
    if (!_attivo) return;
    _passo = testo;
    _scrivi(testo);
  }

  static Future<void> fine(String testo) async {
    if (!_attivo) return;
    _battito?.cancel();
    _battito = null;
    _scrivi('FINE $testo');
    AppLog.instance.info('OCR diagnosi', _righe.join('\n'));
    await _invia();
  }

  static void _scrivi(String testo) {
    final ora = DateTime.now().toIso8601String().substring(11, 19);
    final stato = WidgetsBinding.instance.lifecycleState?.name ?? '?';
    _righe.add('$ora +${_tempo.elapsed.inSeconds}s '
        '[$stato, servizio ${OcrBackgroundService.active ? 'si' : 'NO'}] $testo');
    if (_righe.length > _max) _righe = _righe.sublist(_righe.length - _max);
    final prefs = _prefs;
    if (prefs != null) unawaited(prefs.setStringList(_key, _righe));
  }

  static Future<void> _invia() async {
    try {
      await uploadOcrReport(_righe.join('\n'));
    } catch (_) {}
  }
}

class _Osserva with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!OcrDiag._attivo) return;
    OcrDiag._scrivi('schermo/app: ${state.name}');
    unawaited(OcrDiag._invia());
  }
}
