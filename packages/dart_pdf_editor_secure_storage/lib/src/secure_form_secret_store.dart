import 'dart:convert';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A [PdfFormSecretStore] backed by the platform Keychain/Keystore.
///
/// Existing document values remain one JSON object under
/// `'$keyPrefix$documentId'`, with a reserved index key used by [clearAll].
/// Do not use this on the web: use [InMemoryFormSecretStore] there instead.
class SecureFormSecretStore implements PdfFormSecretStore {
  SecureFormSecretStore({
    FlutterSecureStorage? storage,
    this.keyPrefix = 'pdf_form_secret.',
  }) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Namespace used for document values and their index.
  final String keyPrefix;

  String get _indexKey => '${keyPrefix}__index';

  Future<List<String>> _index() async {
    final raw = await _storage.read(key: _indexKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    return decoded is List ? decoded.cast<String>() : <String>[];
  }

  Future<void> _writeIndex(List<String> ids) =>
      _storage.write(key: _indexKey, value: jsonEncode(ids));

  @override
  Future<Map<String, String>> readAll(String documentId) async {
    final raw = await _storage.read(key: '$keyPrefix$documentId');
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    return {
      for (final entry in decoded.entries)
        if (entry.key is String && entry.value is String)
          entry.key as String: entry.value as String,
    };
  }

  @override
  Future<String?> read(String documentId, String fieldName) async =>
      (await readAll(documentId))[fieldName];

  Future<void> _writeAll(String documentId, Map<String, String> values) async {
    if (values.isEmpty) {
      await clearDocument(documentId);
      return;
    }
    await _storage.write(
      key: '$keyPrefix$documentId',
      value: jsonEncode(values),
    );
    final ids = await _index();
    if (!ids.contains(documentId)) await _writeIndex([...ids, documentId]);
  }

  @override
  Future<void> write(String documentId, String fieldName, String value) async {
    final values = await readAll(documentId);
    values[fieldName] = value;
    await _writeAll(documentId, values);
  }

  @override
  Future<void> remove(String documentId, String fieldName) async {
    final values = await readAll(documentId);
    if (values.remove(fieldName) == null) return;
    await _writeAll(documentId, values);
  }

  @override
  Future<void> clearDocument(String documentId) async {
    await _storage.delete(key: '$keyPrefix$documentId');
    final ids = await _index();
    if (ids.remove(documentId)) await _writeIndex(ids);
  }

  /// Forgets every stored value for every document.
  Future<void> clearAll() async {
    for (final id in await _index()) {
      await _storage.delete(key: '$keyPrefix$id');
    }
    await _storage.delete(key: _indexKey);
  }
}
