// "Stampa a fogli…": la finestra dell'indirizzo della stampante e della pausa.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dart_pdf_editor_app/paced_print.dart';
import 'package:dart_pdf_editor_app/paced_print_ui.dart';

void main() {
  Future<void> open(WidgetTester tester, void Function(PacedPrintSettings?) done,
      {PacedPrintSettings current = const PacedPrintSettings(enabled: true)}) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async =>
                  done(await showPacedPrintSetupDialog(context, current)),
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  testWidgets('un indirizzo valido torna con la pausa scelta', (tester) async {
    PacedPrintSettings? result;
    var closed = false;
    await open(tester, (r) {
      result = r;
      closed = true;
    });
    await tester.enterText(
        find.byKey(const ValueKey('paced-print-setup-host')), '192.168.1.57');
    await tester.tap(find.byKey(const ValueKey('paced-print-setup-ok')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result!.host, '192.168.1.57');
    expect(result!.pauseSeconds, 20);
    expect(result!.enabled, isTrue);
  });

  testWidgets('senza indirizzo non si chiude e dice cosa scrivere',
      (tester) async {
    var closed = false;
    await open(tester, (_) => closed = true);
    await tester.tap(find.byKey(const ValueKey('paced-print-setup-ok')));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    expect(find.textContaining('Scrivi l\'indirizzo'), findsOneWidget);
  });

  testWidgets('Annulla torna null', (tester) async {
    PacedPrintSettings? result = const PacedPrintSettings();
    await open(tester, (r) => result = r);
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
