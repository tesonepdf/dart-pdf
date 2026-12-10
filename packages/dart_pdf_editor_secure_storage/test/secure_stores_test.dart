import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:dart_pdf_editor_secure_storage/dart_pdf_editor_secure_storage.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('reads and updates identities using the existing secure keys', () async {
    final existing = PdfSigningIdentity.generate(name: 'Ada Lovelace');
    FlutterSecureStorage.setMockInitialValues({
      'pdf_signing_identity.__index': '["ada"]',
      'pdf_signing_identity.ada': existing.toPem(),
    });
    final store = SecureIdentityStore();

    expect(await store.ids(), ['ada']);
    expect((await store.load('ada'))?.toPem(), existing.toPem());

    await store.save(
        'grace', PdfSigningIdentity.generate(name: 'Grace Hopper'));
    await store.delete('ada');
    expect(await store.ids(), ['grace']);
  });

  test('reads and updates form secrets using the existing secure keys',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'pdf_form_secret.__index': '["doc-a"]',
      'pdf_form_secret.doc-a': '{"pin":"1234"}',
    });
    final store = SecureFormSecretStore();

    expect(await store.readAll('doc-a'), {'pin': '1234'});
    await store.write('doc-a', 'password', 'secret');
    expect(await store.read('doc-a', 'password'), 'secret');
    await store.remove('doc-a', 'pin');
    await store.clearDocument('doc-a');
    expect(await store.readAll('doc-a'), isEmpty);
    expect(await store.readAll('doc-b'), isEmpty);
  });

  test('clearAll removes indexed documents and their index', () async {
    final store = SecureFormSecretStore();
    await store.write('doc-a', 'pin', '1234');
    await store.write('doc-b', 'pin', '5678');

    await store.clearAll();

    expect(await store.readAll('doc-a'), isEmpty);
    expect(await store.readAll('doc-b'), isEmpty);
  });
}
