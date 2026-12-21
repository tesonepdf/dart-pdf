// Installazione consegnata ad Android: com'e' andata si capisce dopo, dalla
// versione in uso (update_handoff.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dart_pdf_editor_app/update_handoff.dart';

void main() {
  final t0 = DateTime(2026, 12, 21, 7, 0, 0);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('senza nessuna consegna non c\'e\' niente da dire', () async {
    final check = await UpdateHandoff.check(currentBuild: 734, now: t0);
    expect(check.result, HandoffResult.none);
  });

  test('versione in uso uguale alla consegnata: installata', () async {
    await UpdateHandoff.record(targetBuild: 736, now: t0);
    final check = await UpdateHandoff.check(
        currentBuild: 736, now: t0.add(const Duration(seconds: 3)));
    expect(check.result, HandoffResult.installed);
    expect(check.targetBuild, 736);
    // la stessa risposta non si da' due volte
    expect((await UpdateHandoff.check(currentBuild: 736, now: t0)).result,
        HandoffResult.none);
  });

  test('troppo presto dopo la consegna non si giudica', () async {
    await UpdateHandoff.record(targetBuild: 736, now: t0);
    final check = await UpdateHandoff.check(
        currentBuild: 734, now: t0.add(const Duration(seconds: 5)));
    expect(check.result, HandoffResult.none);
    expect(check.targetBuild, 736);
  });

  test('versione ancora vecchia dopo un po\': installazione fallita', () async {
    await UpdateHandoff.record(targetBuild: 736, now: t0);
    final check = await UpdateHandoff.check(
        currentBuild: 734, now: t0.add(const Duration(minutes: 1)));
    expect(check.result, HandoffResult.failed);
    expect(check.targetBuild, 736);
    expect(check.failures, 1);
  });

  test('i fallimenti della stessa build si contano di fila', () async {
    for (var i = 1; i <= 3; i++) {
      await UpdateHandoff.record(targetBuild: 736, now: t0);
      final check = await UpdateHandoff.check(
          currentBuild: 734, now: t0.add(const Duration(minutes: 1)));
      expect(check.failures, i);
    }
  });

  test('un\'installazione riuscita azzera il conteggio', () async {
    await UpdateHandoff.record(targetBuild: 736, now: t0);
    await UpdateHandoff.check(
        currentBuild: 734, now: t0.add(const Duration(minutes: 1)));
    await UpdateHandoff.record(targetBuild: 736, now: t0);
    await UpdateHandoff.check(currentBuild: 736, now: t0);
    await UpdateHandoff.record(targetBuild: 736, now: t0);
    final check = await UpdateHandoff.check(
        currentBuild: 734, now: t0.add(const Duration(minutes: 1)));
    expect(check.failures, 1);
  });

  test('una nota illeggibile si butta senza errori', () async {
    SharedPreferences.setMockInitialValues({'update.handoff': 'non e\' json'});
    final check = await UpdateHandoff.check(currentBuild: 734, now: t0);
    expect(check.result, HandoffResult.none);
  });
}
