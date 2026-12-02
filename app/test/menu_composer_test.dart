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
}
