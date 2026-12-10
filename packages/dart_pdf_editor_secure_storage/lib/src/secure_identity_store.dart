import 'dart:convert';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pdf_document/pdf_document.dart';

/// A [PdfIdentityStore] backed by the platform Keychain/Keystore.
///
/// Existing identities remain under `'$keyPrefix$id'`; the reserved index
/// key keeps identity enumeration compatible with previous app versions.
class SecureIdentityStore implements PdfIdentityStore {
  SecureIdentityStore({
    FlutterSecureStorage? storage,
    this.keyPrefix = 'pdf_signing_identity.',
  }) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Namespace used for identity values and their index.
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
  Future<List<String>> ids() => _index();

  @override
  Future<PdfSigningIdentity?> load(String id) async {
    final pem = await _storage.read(key: '$keyPrefix$id');
    return pem == null ? null : PdfSigningIdentity.fromPem(pem, name: id);
  }

  @override
  Future<void> save(String id, PdfSigningIdentity identity) async {
    await _storage.write(key: '$keyPrefix$id', value: identity.toPem());
    final ids = await _index();
    if (!ids.contains(id)) await _writeIndex([...ids, id]);
  }

  @override
  Future<void> delete(String id) async {
    await _storage.delete(key: '$keyPrefix$id');
    final ids = await _index();
    if (ids.remove(id)) await _writeIndex(ids);
  }
}
