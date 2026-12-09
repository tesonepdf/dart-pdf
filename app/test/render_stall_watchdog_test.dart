import 'package:dart_pdf_editor_app/render_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 12, 9, 12);
  DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

  test('un fotogramma richiesto e non disegnato per 5 s e\' un blocco', () {
    final dog = RenderStallWatchdog();
    expect(dog.tick(now: at(0), frameScheduled: true), isNull);
    for (var s = 1; s < 5; s++) {
      expect(dog.tick(now: at(s), frameScheduled: true), isNull);
    }
    final event = dog.tick(now: at(5), frameScheduled: true);
    expect(event?.kind, RenderWatchdogEventKind.stalled);
    expect(dog.stalled, isTrue);
  });

  test('senza fotogramma richiesto non c\'e\' blocco', () {
    final dog = RenderStallWatchdog();
    for (var s = 0; s < 20; s++) {
      expect(dog.tick(now: at(s), frameScheduled: false), isNull);
    }
    expect(dog.stalled, isFalse);
  });

  test('la ripresa dei fotogrammi chiude il blocco', () {
    final dog = RenderStallWatchdog();
    for (var s = 0; s <= 5; s++) {
      dog.tick(now: at(s), frameScheduled: true);
    }
    dog.frameDrawn(at(6));
    final event = dog.tick(now: at(6), frameScheduled: true);
    expect(event?.kind, RenderWatchdogEventKind.recovered);
    expect(dog.stalled, isFalse);
  });

  test('un salto fra due tick (sospensione) non e\' un blocco', () {
    final dog = RenderStallWatchdog();
    dog.tick(now: at(0), frameScheduled: true);
    expect(dog.tick(now: at(600), frameScheduled: true), isNull);
    expect(dog.stalled, isFalse);
  });

  test('due blocchi ravvicinati si segnalano una volta sola', () {
    final dog = RenderStallWatchdog();
    for (var s = 0; s <= 5; s++) {
      dog.tick(now: at(s), frameScheduled: true);
    }
    dog.frameDrawn(at(6));
    dog.tick(now: at(6), frameScheduled: true);
    for (var s = 7; s <= 14; s++) {
      dog.tick(now: at(s), frameScheduled: true);
    }
    expect(dog.stallsReported, 1);
  });
}
