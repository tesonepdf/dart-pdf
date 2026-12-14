// Paletto 1: le voci del menu ci sono su ogni sistema. Dove il sistema non le
// puo' eseguire, si vede un avviso in italiano e l'errore finisce nel log.
import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dart_pdf_editor_app/app_log.dart';
import 'package:dart_pdf_editor_app/editor_screen.dart';
import 'package:dart_pdf_editor_app/whatsapp_send.dart';

import 'test_finders.dart';

void main() {
  late PdfEditingPreferences prefs;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    prefs = PdfEditingPreferences();
  });

  tearDown(() => prefs.dispose());

  // Il test gira come Linux: WhatsApp e "Apri con" esistono solo su Android.
  // La piattaforma si rimette a posto dentro il test: il controllo del
  // framework avviene prima dei tearDown.
  Future<void> runOnLinux(Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  Future<void> openMenuWithDocument(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: EditorScreen(
        prefs: prefs,
        initialDocument: (bytes: buildClassicPdf(), title: 'Prova.pdf'),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await openAppMenu(tester);
  }

  bool logged(String context) => AppLog.instance.entries.any(
      (e) => e.context == context && e.level == AppLogLevel.errore);

  testWidgets('WhatsApp without Android shows the notice and logs the error',
      (tester) => runOnLinux(() async {
    await openMenuWithDocument(tester);

    // La voce c'e' anche dove non funziona.
    expect(find.byKey(const ValueKey('menu-whatsapp')), findsOneWidget);
    await tapMenuKey(tester, 'menu-whatsapp');
    await tester.pumpAndSettle();

    expect(find.text(WhatsappSend.unsupportedMessage), findsOneWidget);
    expect(logged('Invio WhatsApp'), isTrue);
  }));

  testWidgets('saved-contact WhatsApp without Android shows the same notice',
      (tester) => runOnLinux(() async {
    await openMenuWithDocument(tester);

    expect(find.byKey(const ValueKey('menu-whatsapp-contact')), findsOneWidget);
    await tapMenuKey(tester, 'menu-whatsapp-contact');
    await tester.pumpAndSettle();

    expect(find.text(WhatsappSend.unsupportedMessage), findsOneWidget);
  }));

  testWidgets('Open with ranking without Android shows the notice and logs',
      (tester) => runOnLinux(() async {
    await openMenuWithDocument(tester);

    expect(
        find.byKey(const ValueKey('menu-open-with-rank')), findsOneWidget);
    await tapMenuKey(tester, 'menu-open-with-rank');
    await tester.pumpAndSettle();

    expect(find.textContaining('si gestisce solo su Android'), findsOneWidget);
    expect(logged('Apri con'), isTrue);
  }));
}
