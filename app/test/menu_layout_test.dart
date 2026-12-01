import 'package:dart_pdf_editor_app/menu_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const source = '''
{"version": 1, "areas": [
  {"id": "pages", "blocks": [
    {"title": null, "items": ["b", "a"]},
    {"title": "Ritoccare", "items": ["c"]}]},
  {"id": "view", "blocks": [{"title": "Guide", "items": ["d"]}]}
]}''';

  test('ordine delle macroaree, dei blocchi e delle voci', () {
    final layout = MenuLayout.tryParse(source)!;
    expect(layout.areaOrder, ['pages', 'view']);
    expect(layout.sectionOrder('pages'), [null, 'Ritoccare']);
    final ranks = [for (final id in ['b', 'a', 'c', 'd']) layout.placeOf(id)!.rank];
    expect(ranks, [0, 1, 2, 3]);
    expect(layout.placeOf('c')!.area, 'pages');
    expect(layout.placeOf('c')!.section, 'Ritoccare');
    expect(layout.placeOf('b')!.section, isNull);
  });

  test('una voce che il file non nomina non ha posizione', () {
    expect(MenuLayout.tryParse(source)!.placeOf('zzz'), isNull);
    expect(MenuLayout.tryParse(source)!.sectionOrder('file'), isNull);
  });

  test('una voce ripetuta vale la prima volta', () {
    final layout = MenuLayout.tryParse(
        '{"areas":[{"id":"x","blocks":[{"title":null,"items":["a","a"]}]},'
        '{"id":"y","blocks":[{"title":null,"items":["a"]}]}]}')!;
    expect(layout.placeOf('a')!.area, 'x');
  });

  test('un file non valido da null e il file vuoto non cambia niente', () {
    expect(MenuLayout.tryParse('{non json'), isNull);
    expect(MenuLayout.tryParse('[]'), isNull);
    expect(MenuLayout.tryParse('{"areas": []}')!.isEmpty, isTrue);
  });
}
