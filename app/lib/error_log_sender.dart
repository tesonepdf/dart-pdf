import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';
import 'log_upload.dart';

const _sinceKey = 'log_auto_uploaded_until';

/// Manda in automatico al repo privato note1977/note le voci di errore del
/// Log, e solo quelle (le altre si inviano a mano dal Log, "Invia tutto il
/// log"). Usa il token che il Log ha gia' salvato sul dispositivo: senza
/// token non parte niente. Non scrive mai nel Log: un invio fallito non deve
/// creare un nuovo errore da inviare.
class ErrorLogSender {
  ErrorLogSender._();

  static final ErrorLogSender instance = ErrorLogSender._();

  /// Attesa prima di inviare, per mandare in un file solo gli errori che
  /// arrivano a raffica.
  static const wait = Duration(seconds: 20);

  /// Attesa prima di riprovare dopo un invio non riuscito (rete, token).
  static const retryAfter = Duration(minutes: 5);

  static const _maxPerFile = 50;

  bool _started = false;
  bool _busy = false;
  Timer? _timer;
  DateTime? _since;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    final prefs = await SharedPreferences.getInstance();
    _since = DateTime.tryParse(prefs.getString(_sinceKey) ?? '');
    if (_since == null) {
      // Primo avvio: la storia vecchia non si manda, solo gli errori nuovi.
      _since = DateTime.now();
      await prefs.setString(_sinceKey, _since!.toIso8601String());
    }
    AppLog.instance.addListener(_changed);
    _changed();
  }

  /// Gli errori nati su questo dispositivo e non ancora inviati. Quelli di
  /// "Workflows" arrivano da GitHub, non dal telefono.
  List<AppLogEntry> _pending() => [
        for (final e in AppLog.instance.entries)
          if (e.level == AppLogLevel.errore &&
              e.context != 'Workflows' &&
              e.time.isAfter(_since!))
            e,
      ];

  void _changed() {
    if (_timer != null || _busy || _pending().isEmpty) return;
    _timer = Timer(wait, () {
      _timer = null;
      unawaited(_send());
    });
  }

  Future<void> _send() async {
    if (_busy) return;
    final pending = _pending();
    if (pending.isEmpty) return;
    _busy = true;
    try {
      final token = await savedLogToken();
      if (token == null) return;
      // Lo stesso errore ripetuto va una volta sola nel file.
      final seen = <String>{};
      final unique = <AppLogEntry>[
        for (final e in pending)
          if (seen.add('${e.context}|${e.message}')) e,
      ];
      final batch = unique.length > _maxPerFile
          ? unique.sublist(unique.length - _maxPerFile)
          : unique;
      await uploadErrorLog(token, batch);
      final newest = pending.map((e) => e.time).reduce(
          (a, b) => a.isAfter(b) ? a : b);
      _since = newest;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_sinceKey, newest.toIso8601String());
    } catch (_) {
      // Rete o token non buoni: si riprova piu' tardi, senza scrivere nel Log.
      _timer ??= Timer(retryAfter, () {
        _timer = null;
        unawaited(_send());
      });
    } finally {
      _busy = false;
    }
    _changed();
  }
}
