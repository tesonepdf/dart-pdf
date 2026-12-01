import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_info.dart';
import 'app_log.dart';

const _tokenKey = 'log_upload_token';
const _folder = '/repos/note1977/note/contents/dart-pdf/log';
const _menuFolder = '/repos/note1977/note/contents/dart-pdf/menu';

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

/// Carica l'elenco delle voci del menu ([json]) in note1977/note,
/// dart-pdf/menu, per la pagina in cui si compone il menu. Torna il nome del
/// file.
Future<String> uploadMenuStructure(String token, String json) => _upload(
      token,
      _menuFolder,
      'struttura-menu_${AppInfo.displayVersion}_${_stamp(DateTime.now())}.json',
      json,
    );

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
