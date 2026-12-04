import 'dart:math' as math;

import 'package:dart_pdf_editor_app/app_log.dart';
import 'package:dart_pdf_editor_app/scatola_nera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('ID dispositivo: D- e sei lettere', () {
    expect(nuovoIdDispositivo(math.Random(1)), matches(RegExp(r'^D-[A-Z]{6}$')));
  });

  test('etichette pulite: una riga, al massimo 24 caratteri', () {
    expect(pulisciEtichetta('  Elimina \n  tutto  '), 'Elimina tutto');
    expect(pulisciEtichetta('x' * 80).length, 24);
  });

  test('tocco: veloce e fermo si registra, scorrimento e pressione lunga no', () {
    expect(
        eUnTocco(
            durata: const Duration(milliseconds: 120), spostamento: 3),
        isTrue);
    expect(
        eUnTocco(
            durata: const Duration(milliseconds: 120), spostamento: 60),
        isFalse);
    expect(
        eUnTocco(
            durata: const Duration(milliseconds: 900), spostamento: 2),
        isFalse);
  });

  test('tipi di Log: le tracce hanno il loro filtro', () {
    expect(appLogTypeOf('Traccia · Tocco'), AppLogType.tocchi);
    expect(appLogTypeOf('Traccia · Pagina'), AppLogType.pagine);
    expect(appLogTypeOf('Traccia · Finestra'), AppLogType.pagine);
    expect(appLogTypeOf('Traccia · Ciclo di vita'), AppLogType.avvio);
    expect(appLogTypeOf('Salvataggio documento'), AppLogType.documenti);
    expect(appLogTypeOf('Qualcos\'altro'), AppLogType.app);
  });

  test('voce del Log: l\'ID dispositivo resta nel salvataggio', () {
    final e = AppLogEntry(
      time: DateTime.utc(2026, 12, 3, 10),
      level: AppLogLevel.info,
      context: 'Traccia · Tocco',
      message: 'OK',
      device: 'D-ABCDEF',
    );
    expect(AppLogEntry.fromJson(e.toJson()).device, 'D-ABCDEF');
    final senza = AppLogEntry(
      time: DateTime.utc(2026, 12, 3, 10),
      level: AppLogLevel.info,
      context: 'x',
      message: 'y',
    );
    expect(senza.toJson().containsKey('d'), isFalse);
    expect(AppLogEntry.fromJson(senza.toJson()).device, '');
  });

  test('Log: al massimo 1000 voci e 200 KB, gli errori restano', () {
    final log = AppLog.instance..clear();
    final base = DateTime.utc(2026, 12, 3);
    log.addBatch([
      AppLogEntry(
          time: base,
          level: AppLogLevel.errore,
          context: 'Errore',
          message: 'importante'),
      for (var i = 0; i < 1300; i++)
        AppLogEntry(
          time: base.add(Duration(seconds: i + 1)),
          level: AppLogLevel.info,
          context: 'Traccia · Tocco',
          message: 'm$i',
        ),
    ]);
    expect(log.entries.length, lessThanOrEqualTo(AppLog.maxEntries));
    expect(log.entries.any((e) => e.level == AppLogLevel.errore), isTrue);

    log.clear();
    log.addBatch([
      for (var i = 0; i < 400; i++)
        AppLogEntry(
          time: base.add(Duration(seconds: i)),
          level: AppLogLevel.info,
          context: 'Traccia · Pagina',
          message: 'x' * 2000,
        ),
    ]);
    final peso = log.entries.fold<int>(0, (a, e) => a + AppLog.approxBytes(e));
    expect(peso, lessThanOrEqualTo(AppLog.maxBytes));
    expect(log.entries.length, greaterThanOrEqualTo(50));
    log.clear();
  });

  test('addBatch tiene le voci in ordine di ora', () {
    final log = AppLog.instance..clear();
    final base = DateTime.utc(2026, 12, 3);
    log.addBatch([
      AppLogEntry(
          time: base.add(const Duration(seconds: 5)),
          level: AppLogLevel.info,
          context: 'b',
          message: ''),
      AppLogEntry(
          time: base, level: AppLogLevel.info, context: 'a', message: ''),
    ]);
    expect(log.entries.map((e) => e.context).toList(), ['a', 'b']);
    log.clear();
  });

  testWidgets('tocco: registra il nome del pulsante, mai il testo dei campi',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final log = AppLog.instance..clear();
    final nera = ScatolaNera.instance;
    await nera.install();
    nera.svuota();
    log.clear();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            ElevatedButton(onPressed: () {}, child: const Text('Elimina tutto')),
            const TextField(key: ValueKey('campo')),
          ],
        ),
      ),
    ));
    await tester.tap(find.text('Elimina tutto'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('campo')));
    await tester.pump();
    nera.svuota();
    final tocchi = [
      for (final e in log.entries)
        if (e.context == 'Traccia · Tocco') e.message
    ];
    expect(tocchi, contains('Elimina tutto'));
    expect(tocchi, contains('(campo di testo)'));
    expect(log.deviceId, matches(RegExp(r'^D-')));
    log.clear();
  });
}
