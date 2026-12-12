// Selecting several separate words: Ctrl/Cmd + double-click with a mouse,
// the chip's Add with a finger. Copy takes them all, in page order.

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // fixture text 'Page N' at 72,720 in 24pt Helvetica: 'Page' spans
  // x 72..120, 'N' 132..144
  const scale = 800 / 612;
  Offset view(double x, double y) => Offset(x * scale, (792 - y) * scale);
  final page = view(96, 724);
  final number = view(137, 724);

  Future<PdfViewerController> pump(WidgetTester tester) async {
    final controller = PdfViewerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PdfViewer(
          initialFit: PdfViewerFit.width,
          document: PdfDocument.open(buildMultiPagePdf(1)),
          controller: controller,
        ),
      ),
    ));
    await tester.pump();
    return controller;
  }

  // real time stamps: otherwise every click in a test counts as a
  // double-click of the one before
  var clock = Duration.zero;
  Future<void> doubleClick(WidgetTester tester, Offset at) async {
    clock += const Duration(seconds: 1);
    for (var i = 0; i < 2; i++) {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final stamp = clock + Duration(milliseconds: 60 * i);
      await mouse.down(at, timeStamp: stamp);
      await mouse.up(timeStamp: stamp);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('Ctrl + double-click adds a word, and again removes it',
      (tester) async {
    final controller = await pump(tester);
    await doubleClick(tester, number);
    expect(controller.selectedText, '1');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await doubleClick(tester, page);
    expect(controller.selectedText, 'Page 1'); // page order
    expect(controller.selectionRectsOn(0), hasLength(2)); // not one band

    await doubleClick(tester, number);
    expect(controller.selectedText, 'Page');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  });

  testWidgets('a plain double-click still replaces the selection',
      (tester) async {
    final controller = await pump(tester);
    await doubleClick(tester, number);
    await doubleClick(tester, page);
    expect(controller.selectedText, 'Page');
  });

  testWidgets('Add on the chip collects words by tapping', (tester) async {
    final controller = await pump(tester);
    final press = await tester.startGesture(page);
    await tester.pump(const Duration(milliseconds: 600));
    await press.up();
    await tester.pump();
    expect(controller.selectedText, 'Page');

    await tester
        .tap(find.byKey(const ValueKey('pdf-text-selection-chip-add-word')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.selectedText, 'Page');

    await tester.tapAt(number);
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.selectedText, 'Page 1');

    // a tap away from the text ends it
    await tester.tapAt(view(300, 500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.hasSelection, isFalse);
  });
}
