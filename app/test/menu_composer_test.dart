import 'package:dart_pdf_editor_app/menu_composer.dart';
import 'package:dart_pdf_editor_app/menu_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('il file di disposizione si rilegge cosi come e stato scritto', () {
    final areas = [
      MenuComposerArea('pages', 'Pagine', [
        MenuComposerBlock(null, const [
          MenuComposerItem(id: 'b', label: 'B', toggle: false),
          MenuComposerItem(id: 'a', label: 'A', toggle: true),
        ]),
        MenuComposerBlock('Ritoccare', const [
          MenuComposerItem(id: 'c', label: 'C', toggle: false),
        ]),
      ]),
      MenuComposerArea('view', 'Leggi', []),
    ];
    final json = menuLayoutToJson(areas, now: DateTime.utc(2026, 12, 2, 9, 30));
    final layout = MenuLayout.tryParse(json)!;
    expect(layout.areaOrder, ['pages', 'view']);
    expect(layout.sectionOrder('pages'), [null, 'Ritoccare']);
    expect(layout.placeOf('b')!.rank, 0);
    expect(layout.placeOf('a')!.rank, 1);
    expect(layout.placeOf('c')!.section, 'Ritoccare');
    expect(layout.savedAt, '2026-12-02T09:30:00.000Z');
  });

  test('una macroarea creata, un blocco vuoto e una macroarea eliminata '
      'sopravvivono al salvataggio', () {
    final areas = [
      MenuComposerArea('x1abc', 'Preferiti', [
        MenuComposerBlock(null, const [
          MenuComposerItem(id: 'a', label: 'A', toggle: false),
        ]),
        MenuComposerBlock('Vuoto', []),
      ], custom: true, icon: 'star'),
      MenuComposerArea('view', 'Leggi', []),
      MenuComposerArea('other', 'Altre voci', []),
    ];
    final json = menuLayoutToJson(areas,
        now: DateTime.utc(2026, 12, 4, 8), deleted: ['ocr', 'export']);
    final layout = MenuLayout.tryParse(json)!;
    expect(layout.areaOrder, ['x1abc', 'view', 'other']);
    expect(layout.customAreas.single.id, 'x1abc');
    expect(layout.customAreas.single.title, 'Preferiti');
    expect(layout.customAreas.single.icon, 'star');
    expect(layout.sectionOrder('x1abc'), [null, 'Vuoto']);
    expect(layout.placeOf('a')!.area, 'x1abc');
    expect(layout.deleted, {'ocr', 'export'});
    expect(layout.isAreaDeleted('ocr'), isTrue);
    expect(layout.isAreaDeleted('view'), isFalse);
    expect(layout.isEmpty, isFalse);
  });

  test('"Altre voci" non risulta mai eliminata, nemmeno se il file lo dice', () {
    final layout = MenuLayout.tryParse(
        '{"version":1,"areas":[],"deleted":["other","ocr",7]}')!;
    expect(layout.deleted, {'ocr'});
    expect(layout.isEmpty, isFalse);
  });
}
