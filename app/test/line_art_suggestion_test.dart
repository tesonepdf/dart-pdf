import 'dart:typed_data';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dart_pdf_editor_app/editor_screen.dart';

void main() {
  late PdfEditingPreferences prefs;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    prefs = PdfEditingPreferences();
  });

  tearDown(() => prefs.dispose());

  Uint8List paddedPdf() {
    final source = buildClassicPdf();
    final bytes = Uint8List(source.length + 300 * 1024);
    bytes.setRange(0, source.length, source);
    bytes.fillRange(source.length, bytes.length, 0x20);
    return bytes;
  }

  Future<void> open(
    WidgetTester tester, {
    required Uint8List bytes,
    required Future<int> Function(Uint8List) survey,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: EditorScreen(
        prefs: prefs,
        initialDocument: (bytes: bytes, title: 'Large.pdf'),
        surveyLineArt: survey,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('large scanned line art offers the lossless optimizer',
      (tester) async {
    var surveys = 0;
    await open(
      tester,
      bytes: paddedPdf(),
      survey: (_) async {
        surveys++;
        return 50000;
      },
    );

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(surveys, 1);
    expect(find.byKey(const ValueKey('line-art-size-suggestion')),
        findsOneWidget);

    tester
        .widget<SnackBarAction>(
            find.byKey(const ValueKey('line-art-size-suggestion-action')))
        .onPressed();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reduce-size-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reduce-size-advanced')));
    await tester.pumpAndSettle();

    final scanned = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('reduce-size-scanned-line-art')));
    final complex = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('reduce-size-line-art')));
    expect(scanned.value, isTrue);
    expect(complex.value, isFalse);
  });

  testWidgets('small files and low stroke counts do not prompt',
      (tester) async {
    var surveys = 0;
    await open(
      tester,
      bytes: buildClassicPdf(),
      survey: (_) async {
        surveys++;
        return 50000;
      },
    );
    await tester.pump(const Duration(seconds: 3));
    expect(surveys, 0);
    expect(find.byKey(const ValueKey('line-art-size-suggestion')),
        findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());

    surveys = 0;
    await open(
      tester,
      bytes: paddedPdf(),
      survey: (_) async {
        surveys++;
        return 49999;
      },
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(surveys, 1);
    expect(find.byKey(const ValueKey('line-art-size-suggestion')),
        findsNothing);
  });
}
