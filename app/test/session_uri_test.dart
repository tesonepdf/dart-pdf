import 'package:dart_pdf_editor_app/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('il file in cui Salva riscrive resta nella sessione', () {
    const doc = SessionDocument(
      title: 'contratto.pdf',
      path: '',
      cachePath: 'cache/1',
      uri: 'content://docs/tree/primary%3ADocumenti/document/primary%3AC.pdf',
    );
    final back = SessionDocument.fromJson(doc.toJson());
    expect(back.uri, doc.uri);
    expect(back.title, 'contratto.pdf');
  });

  test('senza file di destinazione il campo non compare', () {
    const doc = SessionDocument(title: 'a.pdf', path: '');
    expect(doc.toJson().containsKey('u'), isFalse);
    expect(SessionDocument.fromJson(doc.toJson()).uri, isNull);
  });
}
