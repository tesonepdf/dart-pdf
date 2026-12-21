import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Com'e' andata l'ultima installazione consegnata ad Android.
enum HandoffResult {
  /// Niente da dire: nessuna consegna in sospeso, o e' passato troppo poco.
  none,

  /// La versione in uso e' quella consegnata (o piu' nuova): installata.
  installed,

  /// Il tempo e' passato e la versione in uso e' ancora la vecchia: Android
  /// non l'ha installata (errore, annullata, file rifiutato).
  failed,
}

/// Il risultato di [UpdateHandoff.check].
class HandoffCheck {
  const HandoffCheck(this.result, {this.targetBuild, this.failures = 0});

  final HandoffResult result;

  /// Il numero build che si voleva installare.
  final int? targetBuild;

  /// Quante volte di fila Android non ha installato questa build (da 1 se
  /// [result] e' [HandoffResult.failed]).
  final int failures;
}

/// Android non dice all'app se un'installazione che le ha consegnato e'
/// riuscita ("App non installata" lo scrive il sistema, non l'app). Si capisce
/// dopo: si annota quale build si e' consegnata e, quando l'app torna davanti,
/// si guarda se la versione in uso e' cambiata. Se no, l'app si svuota da sola
/// la cache dell'aggiornamento e riparte da zero.
class UpdateHandoff {
  const UpdateHandoff._();

  static const _recordKey = 'update.handoff';
  static const _failuresKey = 'update.handoff.failures';

  /// Dopo questo tempo dalla consegna una versione ancora vecchia vale come
  /// installazione fallita (prima l'utente puo' ancora essere nella finestra
  /// di Android).
  static const Duration settle = Duration(seconds: 20);

  /// Annota che la build [targetBuild] e' stata consegnata ad Android.
  static Future<void> record({required int targetBuild, DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _recordKey,
      jsonEncode({
        'target': targetBuild,
        'at': (now ?? DateTime.now()).millisecondsSinceEpoch,
      }),
    );
  }

  /// Guarda com'e' andata l'ultima consegna, con [currentBuild] la build in
  /// uso adesso. Una consegna riuscita o fallita si toglie dall'elenco: la
  /// stessa risposta non si da' due volte.
  static Future<HandoffCheck> check({
    required int currentBuild,
    DateTime? now,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_recordKey);
    if (raw == null) return const HandoffCheck(HandoffResult.none);
    int? target;
    int? at;
    try {
      final map = jsonDecode(raw);
      if (map is Map) {
        target = (map['target'] as num?)?.toInt();
        at = (map['at'] as num?)?.toInt();
      }
    } catch (_) {
      // nota illeggibile: si butta
    }
    if (target == null || at == null) {
      await prefs.remove(_recordKey);
      return const HandoffCheck(HandoffResult.none);
    }
    if (currentBuild >= target) {
      await prefs.remove(_recordKey);
      await prefs.remove(_failuresKey);
      return HandoffCheck(HandoffResult.installed, targetBuild: target);
    }
    final waited =
        (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(at));
    if (waited < settle) {
      return HandoffCheck(HandoffResult.none, targetBuild: target);
    }
    await prefs.remove(_recordKey);
    final counts = _readFailures(prefs);
    final failures = (counts['$target'] ?? 0) + 1;
    counts['$target'] = failures;
    await prefs.setString(_failuresKey, jsonEncode(counts));
    return HandoffCheck(
      HandoffResult.failed,
      targetBuild: target,
      failures: failures,
    );
  }

  static Map<String, int> _readFailures(SharedPreferences prefs) {
    final raw = prefs.getString(_failuresKey);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw);
      if (map is Map) {
        return {
          for (final e in map.entries)
            if (e.value is num) '${e.key}': (e.value as num).toInt(),
        };
      }
    } catch (_) {
      // illeggibile: si riparte da zero
    }
    return {};
  }
}
