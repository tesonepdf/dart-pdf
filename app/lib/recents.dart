import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'devtools.dart';
import 'pdf_cache.dart';
import 'app_log.dart';

/// One entry in the "recent documents" list shown on the welcome screen.
@immutable
class RecentFile {
  const RecentFile({
    required this.title,
    this.path,
    this.cachePath,
    this.cacheAvailable = true,
    this.bookmark,
    this.uri,
    required this.openedAt,
  });

  /// Android: il file (`content://`) in cui "Salva" riscrive il documento, se
  /// esiste (file scelto con permesso di scrittura o ultimo "Salva con
  /// nome"). Con questo il documento si ritrova sempre sotto la stessa voce,
  /// anche quando la copia privata cambia a ogni salvataggio, e riaprirlo
  /// rilegge il file vero.
  final String? uri;

  final String title;

  /// The on-disk path, when the document was opened from a real file (desktop).
  /// Null on web/mobile, where the picker hands back a sandboxed copy with no
  /// durable path. This is also the writable origin for an in-place save, so
  /// only a genuine picked path belongs here - never a [cachePath].
  final String? path;

  /// The app-private snapshot of a pick's bytes (a private file on mobile, an
  /// IndexedDB blob on web - see pdf_cache.dart). Lets the entry reopen without
  /// a fresh pick when there is no reusable [path]; not a writable origin, so
  /// saves still go through save-as.
  final String? cachePath;

  /// Evicted snapshots retain their identity/title in Recents, but need a pick.
  final bool cacheAvailable;

  /// macOS security-scoped bookmark for [path], when available.
  final String? bookmark;

  /// Epoch milliseconds of the most recent open - drives ordering.
  final int openedAt;

  /// Stable identity: the path when present (so the same file dedupes across
  /// renames of the tab title), else the content-addressed cache path, else the
  /// title.
  String get id => path ?? uri ?? cachePath ?? title;

  /// The path to read the document back from - the real origin when present,
  /// otherwise the private snapshot. Null when neither is available (web).
  String? get readPath {
    if (path != null && path!.isNotEmpty) return path;
    if (cacheAvailable && cachePath != null && cachePath!.isNotEmpty) {
      return cachePath;
    }
    return null;
  }

  /// True when this entry can be reopened directly (we hold a usable path).
  bool get isReopenable => readPath != null;

  Map<String, dynamic> toJson() => {
        't': title,
        if (path != null) 'p': path,
        if (cachePath != null) 'c': cachePath,
        if (!cacheAvailable) 'a': false,
        if (bookmark != null) 'b': bookmark,
        if (uri != null) 'u': uri,
        'o': openedAt,
      };

  factory RecentFile.fromJson(Map<String, dynamic> j) => RecentFile(
        title: (j['t'] as String?) ?? 'Untitled',
        path: j['p'] as String?,
        cachePath: j['c'] as String?,
        cacheAvailable: j['a'] != false,
        bookmark: j['b'] as String?,
        uri: j['u'] as String?,
        openedAt: (j['o'] as num?)?.toInt() ?? 0,
      );
}

/// A persisted, most-recent-first list of opened documents, never trimmed on
/// its own: entries leave only when the user removes them (or clears the list). Backed by `shared_preferences`; when storage is unavailable (widget
/// tests) it degrades to an in-memory list so the UI stays deterministic with
/// no mocking, mirroring how [PdfEditingPreferences] handles the same case.
class RecentsStore extends ChangeNotifier {
  RecentsStore({CachedPdfKeyResolver? resolveCacheKey})
      : _resolveCacheKey = resolveCacheKey ?? resolveCachedPdfKey;

  // Formato vecchio: un solo testo con tutto l'elenco. Si legge solo per
  // passare al formato nuovo (una chiave per file) e poi si toglie.
  static const _legacyKey = 'dart_pdf_editor_app.recents';

  // Formato nuovo: una chiave per ogni file recente, cosi' a ogni modifica si
  // scrive solo la voce che cambia.
  static const _entryPrefix = 'dart_pdf_editor_app.recents.e.';

  static String _entryKey(String id) => '$_entryPrefix${Uri.encodeComponent(id)}';

  final CachedPdfKeyResolver _resolveCacheKey;
  final List<RecentFile> _items = [];
  bool _loaded = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // Le operazioni asincrone (load, add, ...) possono finire dopo la chiusura
  // dell'archivio: in quel caso non c'e' piu' nessuno da avvisare.
  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  List<RecentFile> get items => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;

  /// Loads the persisted list. Safe to call more than once; a no-op after the
  /// first successful load.
  Future<void> load() => _loading ??= _doLoad();

  Future<void>? _loading;

  Future<void> _doLoad() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final loaded = <RecentFile>[];
      var migrated = false;
      for (final key in prefs.getKeys().where((k) => k.startsWith(_entryPrefix))) {
        final raw = prefs.getString(key);
        if (raw == null) continue;
        try {
          final m = jsonDecode(raw);
          if (m is Map) loaded.add(RecentFile.fromJson(m.cast<String, dynamic>()));
        } catch (_) {
          // Voce rovinata: si salta, le altre restano.
        }
      }
      final legacy = prefs.getString(_legacyKey);
      if (legacy != null) {
        final decoded = jsonDecode(legacy);
        if (decoded is List) {
          final known = {for (final e in loaded) e.id};
          for (final m in decoded.whereType<Map>()) {
            final entry = RecentFile.fromJson(m.cast<String, dynamic>());
            if (known.add(entry.id)) loaded.add(entry);
          }
        }
        migrated = true;
      }
      if (loaded.isEmpty && !migrated) return;
      // An app update can move the private snapshot store (iOS changes the
      // data container path), so re-anchor each snapshot before trusting it.
      final rebasedEntries = <RecentFile>[];
      for (var i = 0; i < loaded.length; i++) {
        final entry = loaded[i];
        final cachePath = entry.cachePath;
        if (cachePath == null) continue;
        final live = await _resolveCacheKey(cachePath);
        if (live == null || (live == cachePath && entry.cacheAvailable)) {
          continue;
        }
        loaded[i] = RecentFile(
          title: entry.title,
          path: entry.path,
          cachePath: live,
          bookmark: entry.bookmark,
          uri: entry.uri,
          openedAt: entry.openedAt,
        );
        rebasedEntries.add(loaded[i]);
      }
      _items
        ..clear()
        ..addAll(loaded);
      _sort();
      notifyListeners();
      AppLog.instance
          .ok('Recenti', 'Caricati ${loaded.length} file recenti');
      if (migrated) {
        await _writeEntries(loaded, 'Passati al formato nuovo (una voce per file)');
        await prefs.remove(_legacyKey);
      } else if (rebasedEntries.isNotEmpty) {
        await _writeEntries(rebasedEntries, 'Percorso della copia aggiornato');
      }
    } catch (e) {
      AppLog.instance.error('Recenti', 'Caricamento non riuscito: $e');
      // No storage (tests) - keep the in-memory list.
      AppDevTools.instance
          .addLog('recents load failed: $e', level: DevLogLevel.error);
    }
  }

  /// Records (or refreshes) a recently opened document at the front.
  ///
  /// Con [keepPosition] una voce che c'e' gia' resta dov'e', con la sua data
  /// di apertura: serve a chi registra un SALVATAGGIO (anche automatico, che
  /// scatta su tutti i documenti aperti): salvare non e' aprire, e non deve
  /// rimescolare l'elenco ne' cambiare "Aperto il". Una voce nuova va in
  /// cima come sempre.
  Future<void> add(
      {required String title,
      String? path,
      String? cachePath,
      String? bookmark,
      String? uri,
      bool keepPosition = false,
      bool onlyIfMissing = false}) async {
    await load();
    // Solo per non perdere una voce: se c'e' gia', ora e posto restano quelli.
    if (onlyIfMissing &&
        _items.any((e) =>
            (path != null && e.path == path) ||
            (uri != null && e.uri == uri) ||
            (cachePath != null && e.cachePath == cachePath))) {
      return;
    }
    // Sempre maggiore di quello della voce piu' recente: due aperture nello
    // stesso millisecondo non devono avere lo stesso istante, altrimenti
    // l'ordine al ricaricamento dipenderebbe dall'ordine delle chiavi salvate.
    var openedAt = DateTime.now().millisecondsSinceEpoch;
    if (_items.isNotEmpty && _items.first.openedAt >= openedAt) {
      openedAt = _items.first.openedAt + 1;
    }
    final entry = RecentFile(
      title: title,
      path: path,
      cachePath: cachePath,
      bookmark: bookmark,
      uri: uri,
      openedAt: openedAt,
    );
    final at = _items.indexWhere((e) => e.id == entry.id);
    final existed = at >= 0;
    if (existed && keepPosition) {
      final old = _items[at];
      final kept = RecentFile(
        title: title,
        path: path,
        cachePath: cachePath,
        bookmark: bookmark,
        uri: uri,
        openedAt: old.openedAt,
      );
      _items[at] = kept;
      notifyListeners();
      await _writeEntries([kept], 'Aggiornato senza spostarlo: ${kept.title}');
      return;
    }
    _items.removeWhere((e) => e.id == entry.id);
    _items.insert(0, entry);
    notifyListeners();
    await _writeEntries([entry],
        existed ? 'Spostato in cima: ${entry.title}' : 'Aggiunto: ${entry.title}');
  }

  Future<void> remove(String id) async {
    await load();
    final before = _items.length;
    _items.removeWhere((e) => e.id == id);
    notifyListeners();
    if (_items.length == before) return;
    await _deleteEntries([id], 'Tolto dall\'elenco');
  }

  /// Updates a document's display/share name, preserving its source and order.
  Future<void> rename(String id, String title) async {
    await load();
    final index = _items.indexWhere((entry) => entry.id == id);
    if (index < 0 || _items[index].title == title) return;
    final entry = _items[index];
    _items[index] = RecentFile(
      title: title,
      path: entry.path,
      cachePath: entry.cachePath,
      cacheAvailable: entry.cacheAvailable,
      bookmark: entry.bookmark,
      uri: entry.uri,
      openedAt: entry.openedAt,
    );
    notifyListeners();
    final renamed = _items[index];
    // Se l'identita' e' il titolo, cambia anche la chiave: si toglie la vecchia.
    if (renamed.id != id) await _deleteEntries([id], null);
    await _writeEntries([renamed], 'Rinominato: ${renamed.title}');
  }

  Future<void> clear() async {
    await load();
    final ids = [for (final e in _items) e.id];
    _items.clear();
    notifyListeners();
    await _deleteEntries(ids, 'Elenco svuotato');
  }

  /// Reconciles only the keys inspected by the caller, so a concurrent add
  /// isn't marked missing using an older inventory. Keeps ordering/identity.
  Future<void> updateCachedAvailability(
      Set<String> checked, Set<String> available) async {
    if (_disposed) return;
    final changedEntries = <RecentFile>[];
    for (var i = 0; i < _items.length; i++) {
      final entry = _items[i];
      if (!checked.contains(entry.cachePath)) continue;
      final exists = available.contains(entry.cachePath);
      if (entry.cacheAvailable == exists) continue;
      _items[i] = RecentFile(
          title: entry.title,
          path: entry.path,
          cachePath: entry.cachePath,
          cacheAvailable: exists,
          bookmark: entry.bookmark,
          uri: entry.uri,
          openedAt: entry.openedAt);
      changedEntries.add(_items[i]);
    }
    if (changedEntries.isEmpty) return;
    notifyListeners();
    await _writeEntries(
        changedEntries, 'Disponibilita\' della copia aggiornata');
  }

  void _sort() => _items.sort((a, b) => b.openedAt.compareTo(a.openedAt));

  /// Scrive solo le voci indicate (una chiave ciascuna), senza toccare le altre.
  Future<void> _writeEntries(List<RecentFile> entries, String what) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final e in entries) {
        await prefs.setString(_entryKey(e.id), jsonEncode(e.toJson()));
      }
      AppLog.instance.ok('Recenti', '$what (${entries.length} voce salvata, '
          '${_items.length} in elenco)');
    } catch (e) {
      AppLog.instance.error('Recenti', 'Salvataggio non riuscito: $e');
      // No storage - nothing to persist.
      AppDevTools.instance
          .addLog('recents persist failed: $e', level: DevLogLevel.error);
    }
  }

  Future<void> _deleteEntries(List<String> ids, String? what) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final id in ids) {
        await prefs.remove(_entryKey(id));
      }
      if (what != null) {
        AppLog.instance.ok('Recenti', '$what (${ids.length} voci tolte, '
            '${_items.length} in elenco)');
      }
    } catch (e) {
      AppLog.instance.error('Recenti', 'Salvataggio non riuscito: $e');
      AppDevTools.instance
          .addLog('recents persist failed: $e', level: DevLogLevel.error);
    }
  }
}
