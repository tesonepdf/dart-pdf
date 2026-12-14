// Paletto 1: ogni memoria dell'app (annulla/ripeti, stampa differita, modifiche
// non salvate, foto d'origine, miniature, copie dei documenti, font importati,
// font di sistema, lavori OCR) ha la versione nativa (_io), quella del
// browser (_web) e quella di riserva (_stub), scelte dal file senza suffisso.
// E dove la versione nativa e quella web hanno un limite (per esempio "ultime
// 20 foto"), il limite e' lo stesso.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Le memorie con una versione per ogni sistema.
const _memories = [
  'deferred_print_store',
  'edit_history_store',
  'ocr_job_store',
  'photo_source_store',
  'recent_thumbnail_store',
  'unsaved_changes_store',
  'user_fonts',
  'platform_fonts',
  'pdf_cache',
];

String _read(String name) => File('lib/$name').readAsStringSync();

/// Le costanti numeriche e di durata, per nome: `const int _kKeepPhotos = 20;`
Map<String, String> _limits(String source) => {
      for (final m in RegExp(
              r'^const\s+(?:int|double|Duration)\s+(_?k\w+)\s*=\s*([^;]+);',
              multiLine: true)
          .allMatches(source))
        m.group(1)!: m.group(2)!.replaceAll(RegExp(r'\s+'), ''),
    };

void main() {
  group('memorie con versione web e nativa', () {
    for (final memory in _memories) {
      test('$memory ha _io, _web e _stub, scelte dal file principale', () {
        for (final suffix in ['io', 'web', 'stub']) {
          expect(File('lib/${memory}_$suffix.dart').existsSync(), isTrue,
              reason: 'manca lib/${memory}_$suffix.dart');
        }
        final selector = _read('$memory.dart');
        expect(selector, contains('${memory}_stub.dart'));
        expect(selector, contains('${memory}_io.dart'));
        expect(selector, contains('${memory}_web.dart'));
      });

      test('$memory ricorda le stesse cose sul web e sul telefono', () {
        final io = _limits(_read('${memory}_io.dart'));
        final web = _limits(_read('${memory}_web.dart'));
        for (final name in io.keys.where(web.containsKey)) {
          expect(web[name], io[name],
              reason: '$memory: $name e\' diverso tra nativo e web');
        }
      });
    }

    test('le foto d\'origine tengono le ultime 20 sia sul web sia nativo', () {
      expect(_limits(_read('photo_source_store_io.dart'))['_kKeepPhotos'],
          '20');
      expect(_limits(_read('photo_source_store_web.dart'))['_kKeepPhotos'],
          '20');
    });

    test('annulla/ripeti tiene le ultime 60 cronologie sia sul web sia nativo',
        () {
      expect(_limits(_read('edit_history_store_io.dart'))['_kKeepHistories'],
          '60');
      expect(_limits(_read('edit_history_store_web.dart'))['_kKeepHistories'],
          '60');
    });
  });
}
