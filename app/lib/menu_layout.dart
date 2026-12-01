import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// Dove sta una voce del menu secondo il file di disposizione.
class MenuPlace {
  const MenuPlace(
      {required this.area, required this.section, required this.rank});

  /// L'id della macroarea (`create`, `file`, `view`...).
  final String area;

  /// Il titolo del blocco dentro la macroarea; null per il blocco senza titolo.
  final String? section;

  /// La posizione assoluta: le voci si ordinano per questo numero.
  final int rank;
}

/// La disposizione del menu scritta da chi lo compone (`assets/menu_layout.json`).
///
/// Dice, per ogni macroarea, i blocchi in ordine e, per ogni blocco, le voci in
/// ordine. Le voci che il file non nomina restano dove le mette il codice,
/// dopo quelle del file: una funzione nuova non resta mai senza posto. Il file
/// e' dentro l'app, quindi il menu e la ricerca sono uguali su ogni sistema.
///
/// ```json
/// {"version": 1, "areas": [
///   {"id": "create", "blocks": [
///     {"title": null, "items": ["new-document"]},
///     {"title": "Da zero", "items": ["scan-document"]}]}]}
/// ```
class MenuLayout {
  const MenuLayout._(this._places, this.areaOrder, this._sections);

  /// Nessuna disposizione: vale quella del codice.
  static const MenuLayout empty = MenuLayout._({}, [], {});

  final Map<String, MenuPlace> _places;

  /// Gli id delle macroaree nell'ordine del file.
  final List<String> areaOrder;
  final Map<String, List<String?>> _sections;

  bool get isEmpty => _places.isEmpty && areaOrder.isEmpty;

  MenuPlace? placeOf(String commandId) => _places[commandId];

  /// I blocchi di una macroarea nell'ordine del file, o null se il file non
  /// dice niente di quella macroarea.
  List<String?>? sectionOrder(String area) => _sections[area];

  /// Legge il file; null se non e' un file di disposizione valido.
  static MenuLayout? tryParse(String source) {
    try {
      final json = jsonDecode(source);
      if (json is! Map || json['areas'] is! List) return null;
      final places = <String, MenuPlace>{};
      final areaOrder = <String>[];
      final sections = <String, List<String?>>{};
      var rank = 0;
      for (final area in json['areas'] as List) {
        if (area is! Map || area['id'] is! String) continue;
        final id = area['id'] as String;
        if (areaOrder.contains(id)) continue;
        areaOrder.add(id);
        final titles = sections.putIfAbsent(id, () => []);
        for (final block in (area['blocks'] as List? ?? const [])) {
          if (block is! Map) continue;
          final title = block['title'];
          final section = title is String && title.isNotEmpty ? title : null;
          if (!titles.contains(section)) titles.add(section);
          for (final item in (block['items'] as List? ?? const [])) {
            if (item is! String || places.containsKey(item)) continue;
            places[item] = MenuPlace(area: id, section: section, rank: rank++);
          }
        }
      }
      return MenuLayout._(places, areaOrder, sections);
    } catch (_) {
      return null;
    }
  }

  /// Carica `assets/menu_layout.json`; senza file o con un file rovinato vale
  /// la disposizione del codice.
  static Future<MenuLayout> load({AssetBundle? bundle}) async {
    try {
      final text =
          await (bundle ?? rootBundle).loadString('assets/menu_layout.json');
      return tryParse(text) ?? empty;
    } catch (_) {
      return empty;
    }
  }
}
