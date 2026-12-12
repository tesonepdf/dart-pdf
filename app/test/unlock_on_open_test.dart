import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:dart_pdf_editor_app/document_tab.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a protected PDF opens without protection, ready to be saved', () {
    SharedPreferences.setMockInitialValues({});
    final preferences = PdfEditingPreferences();
    addTearDown(preferences.dispose);
    final tab = DocumentTab.document(
      title: 'Banca.pdf',
      bytes: buildEncryptedPdf(),
      preferences: preferences,
    );
    addTearDown(tab.dispose);

    expect(tab.session!.document.cos.isEncrypted, isFalse);
    expect(tab.isDirty, isTrue);
  });
}
