import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_info.dart';
import 'app_log.dart';

const _tokenKey = 'log_upload_token';
const _folder = '/repos/note1977/note/contents/dart-pdf/log';

/// GitHub ha rifiutato il token per questo repo. Il token salvato e' gia' stato
/// dimenticato.
class LogTokenRejected implements Exception {
  const LogTokenRejected(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Il token GitHub per inviare il Log, se e' gia' stato inserito.
Future<String?> savedLogToken() async {
  final prefs = await SharedPreferences.getInstance();
  final token = prefs.getString(_tokenKey);
  return token == null || token.trim().isEmpty ? null : token.trim();
}

Future<void> saveLogToken(String? token) async {
  final prefs = await SharedPreferences.getInstance();
  if (token == null || token.trim().isEmpty) {
    await prefs.remove(_tokenKey);
  } else {
    await prefs.setString(_tokenKey, token.trim());
  }
}

/// Carica il Log intero nel repo privato note1977/note, cartella dart-pdf/log,
/// in un file che ha l'identificativo della build nel nome. Torna il nome del
/// file; se GitHub rifiuta, lancia un errore con il motivo.
Future<String> uploadLog(String token) {
  final now = DateTime.now();
  return _upload(
    token,
    _folder,
    '${AppInfo.displayVersion}_${_stamp(now)}.txt',
    'DartPDF ${AppInfo.displayVersion}\n'
        'Inviato il ${now.toIso8601String()}\n\n${AppLog.instance.asText()}',
  );
}

const _errorFolder = '/repos/note1977/note/contents/dart-pdf/log/errori';

/// Carica solo le voci di errore [errors] nel repo privato note1977/note,
/// cartella dart-pdf/log/errori. E' l'invio automatico: niente voci normali.
Future<String> uploadErrorLog(String token, List<AppLogEntry> errors) {
  final now = DateTime.now();
  final b = StringBuffer()
    ..writeln('DartPDF ${AppInfo.displayVersion}')
    ..writeln('Inviato in automatico il ${now.toIso8601String()}')
    ..writeln('Solo errori: ${errors.length}')
    ..writeln();
  for (final e in errors) {
    b.writeln('[${e.time.toIso8601String()}] ERRORE - ${e.context}');
    if (e.device.isNotEmpty) b.writeln('Dispositivo: ${e.device}');
    b.writeln(e.message.length > 6000
        ? '${e.message.substring(0, 6000)}\n[...]'
        : e.message);
    b.writeln();
  }
  return _upload(token, _errorFolder,
      '${AppInfo.displayVersion}_${_stamp(now)}_errori.txt', b.toString());
}

/// Il resoconto di un OCR (solo conteggi), in dart-pdf/log/ocr. Parte da
/// solo, col token gia' salvato; senza token non parte niente.
Future<void> uploadOcrReport(String text) async {
  try {
    final token = await savedLogToken();
    if (token == null) return;
    await _upload(token, '/repos/note1977/note/contents/dart-pdf/log/ocr',
        '${AppInfo.displayVersion}_${_stamp(DateTime.now())}_ocr.txt', text);
  } catch (e) {
    AppLog.instance.info('OCR', 'Resoconto non inviato: $e');
  }
}

const _menuLayoutPath = '/repos/note1977/note/contents/dart-pdf/menu/menu-layout.json';

/// Scrive la disposizione del menu ([json]) in note1977/note,
/// dart-pdf/menu/menu-layout.json, cosi' gli altri dispositivi la prendono.
/// Se il file c'e' gia' lo sostituisce.
Future<void> uploadMenuLayout(String token, String json) async {
  final headers = {
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
  };
  String? sha;
  final existing = await http.get(Uri.https('api.github.com', _menuLayoutPath),
      headers: headers);
  if (existing.statusCode == 200) {
    final body = jsonDecode(existing.body);
    if (body is Map && body['sha'] is String) sha = body['sha'] as String;
  } else if (existing.statusCode == 401 ||
      existing.statusCode == 403 ||
      existing.statusCode == 404 && await _repoUnreachable(headers)) {
    await saveLogToken(null);
    throw const LogTokenRejected(
        'Il token non ha accesso a note1977/note. Serve quello delle note.');
  }
  final response = await http.put(
    Uri.https('api.github.com', _menuLayoutPath),
    headers: {...headers, 'Content-Type': 'application/json'},
    body: jsonEncode({
      'message': 'Disposizione del menu',
      'content': base64Encode(utf8.encode(json)),
      'branch': 'main',
      if (sha != null) 'sha': sha,
    }),
  );
  if (response.statusCode != 200 && response.statusCode != 201) {
    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        response.statusCode == 404) {
      await saveLogToken(null);
      throw const LogTokenRejected(
          'Il token non ha accesso a note1977/note. Serve quello delle note.');
    }
    throw Exception('errore ${response.statusCode}');
  }
}

/// Un 404 sul file della disposizione puo' voler dire "file non ancora
/// creato" oppure "token senza accesso al repo": si distingue guardando il
/// repo.
Future<bool> _repoUnreachable(Map<String, String> headers) async {
  final repo = await http.get(
      Uri.https('api.github.com', '/repos/note1977/note'),
      headers: headers);
  return repo.statusCode != 200;
}

/// La disposizione del menu salvata nel repo, o null se non c'e' ancora o non
/// si riesce a leggere (rete, token): chi la chiama lo tratta come "niente di
/// nuovo".
Future<String?> fetchMenuLayout(String token) async {
  try {
    final response = await http.get(
      Uri.https('api.github.com', _menuLayoutPath),
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github.raw',
      },
    ).timeout(const Duration(seconds: 8));
    return response.statusCode == 200 ? utf8.decode(response.bodyBytes) : null;
  } catch (_) {
    return null;
  }
}

/// Com'e' andata la lettura della disposizione dal repo.
enum MenuFetchKind {
  /// Letta: il testo e' in [MenuFetch.body].
  found,

  /// Il repo risponde ma il file non c'e' ancora.
  missing,

  /// Il token non ha accesso al repo delle note.
  rejected,

  /// Rete o GitHub non raggiungibili.
  failed,
}

class MenuFetch {
  const MenuFetch(this.kind, [this.body]);

  final MenuFetchKind kind;
  final String? body;
}

/// Come [fetchMenuLayout], ma dice anche perche' non e' riuscita: serve al
/// pulsante "Sincronizza ora" e all'avviso prima di sovrascrivere.
Future<MenuFetch> fetchMenuLayoutChecked(String token) async {
  try {
    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github.raw',
    };
    final response = await http
        .get(Uri.https('api.github.com', _menuLayoutPath), headers: headers)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode == 200) {
      return MenuFetch(
          MenuFetchKind.found, utf8.decode(response.bodyBytes));
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      return const MenuFetch(MenuFetchKind.rejected);
    }
    if (response.statusCode == 404) {
      // 404: file non ancora creato, oppure token senza accesso al repo.
      return await _repoUnreachable(
              {...headers, 'Accept': 'application/vnd.github+json'})
          ? const MenuFetch(MenuFetchKind.rejected)
          : const MenuFetch(MenuFetchKind.missing);
    }
    return const MenuFetch(MenuFetchKind.failed);
  } catch (_) {
    return const MenuFetch(MenuFetchKind.failed);
  }
}

String _stamp(DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${now.year}${two(now.month)}${two(now.day)}-'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}';
}

Future<String> _upload(
    String token, String folder, String name, String text) async {
  final response = await http.put(
    Uri.https('api.github.com', '$folder/$name'),
    headers: {
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github+json',
      'Content-Type': 'application/json',
    },
    body: jsonEncode({
      'message': 'Log $name',
      'content': base64Encode(utf8.encode(text)),
      'branch': 'main',
    }),
  );
  if (response.statusCode == 201 || response.statusCode == 200) return name;
  var reason = 'errore ${response.statusCode}';
  try {
    final body = jsonDecode(response.body);
    if (body is Map && body['message'] is String) {
      reason = '${response.statusCode}: ${body['message']}';
    }
  } catch (_) {}
  // 401 e 403: token scaduto o senza permesso. 404: GitHub risponde cosi' anche
  // quando il token non ha accesso al repo (per esempio quello di dart-pdf al
  // posto di quello delle note). In tutti e tre i casi il token salvato non
  // serve piu': si dimentica e se ne chiede uno nuovo.
  if (response.statusCode == 401 ||
      response.statusCode == 403 ||
      response.statusCode == 404) {
    await saveLogToken(null);
    throw LogTokenRejected(
        'Il token non ha accesso a note1977/note (errore ${response.statusCode}). '
        'Serve quello delle note.');
  }
  throw Exception(reason);
}
