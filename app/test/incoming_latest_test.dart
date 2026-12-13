// Quando un'altra app chiede di aprire piu' file uno dopo l'altro, resta
// aperto solo l'ultimo file richiesto, in primo piano. Un file vuoto non apre
// niente e avvisa.
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dart_pdf_editor_app/editor_screen.dart';
import 'package:dart_pdf_editor_app/incoming_file.dart';

import 'test_finders.dart';

void main() {
  group('EditorScreen file in arrivo', () {
    late PdfEditingPreferences prefs;
    late Directory tempDir;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      prefs = PdfEditingPreferences();
      tempDir = Directory.systemTemp.createTempSync('dartpdf_latest_test');
    });

    tearDown(() {
      prefs.dispose();
      tempDir.deleteSync(recursive: true);
    });

    String seedFile(String name) {
      final path = '${tempDir.path}/$name';
      File(path).writeAsBytesSync(PdfBlankDocument.create(pageCount: 1));
      return path;
    }

    Finder tabTitle(String name) => find.descendant(
          of: find.byKey(const ValueKey('tab-strip')),
          matching: findMiddleEllipsisText(name),
        );

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
    }

    // Una richiesta di un'altra app per un solo file, senza aspettare l'esito.
    Future<void> requestOpen(WidgetTester tester, Map<String, Object?> file) =>
        tester.runAsync(() async {
          const codec = StandardMethodCodec();
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            IncomingFileService.channelName,
            codec.encodeMethodCall(MethodCall('openFile', file)),
            (_) {},
          );
        });

    // Piu' richieste una dopo l'altra, nello stesso istante: la seconda arriva
    // mentre la prima si sta ancora aprendo.
    Future<void> requestOpenInARow(
            WidgetTester tester, List<Map<String, Object?>> files) =>
        tester.runAsync(() async {
          const codec = StandardMethodCodec();
          await Future.wait([
            for (final file in files)
              tester.binding.defaultBinaryMessenger.handlePlatformMessage(
                IncomingFileService.channelName,
                codec.encodeMethodCall(MethodCall('openFile', file)),
                (_) {},
              ),
          ]);
        });

    Future<void> runOnLinux(Future<void> Function() body) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await body();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    testWidgets('two requests in a row leave only the last file open',
        (tester) async {
      await runOnLinux(() async {
        final first = seedFile('prima.pdf');
        final second = seedFile('seconda.pdf');
        await tester.pumpWidget(MaterialApp(home: EditorScreen(prefs: prefs)));
        await settle(tester);

        await requestOpenInARow(tester, [
          {'name': 'prima.pdf', 'path': first},
          {'name': 'seconda.pdf', 'path': second},
        ]);
        await settle(tester);

        expect(tabTitle('seconda.pdf'), findsOneWidget);
        expect(tabTitle('prima.pdf'), findsNothing);
      });
    });

    testWidgets('a single request still opens its file', (tester) async {
      await runOnLinux(() async {
        final only = seedFile('unica.pdf');
        await tester.pumpWidget(MaterialApp(home: EditorScreen(prefs: prefs)));
        await settle(tester);

        await requestOpen(tester, {'name': 'unica.pdf', 'path': only});
        await settle(tester);

        expect(tabTitle('unica.pdf'), findsOneWidget);
      });
    });

    testWidgets('an empty file opens nothing and says so', (tester) async {
      await runOnLinux(() async {
        await tester.pumpWidget(MaterialApp(home: EditorScreen(prefs: prefs)));
        await settle(tester);

        await requestOpen(
            tester, {'name': 'vuoto.pdf', 'bytes': Uint8List(0)});
        await settle(tester);

        expect(tabTitle('vuoto.pdf'), findsNothing);
        expect(find.textContaining('vuoto'), findsWidgets);
      });
    });
  });
}
