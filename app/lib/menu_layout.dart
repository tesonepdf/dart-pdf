import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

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

/// Una macroarea creata da chi compone il menu: non esiste nel codice, quindi
/// nome e icona stanno nel file di disposizione.
class MenuCustomArea {
  const MenuCustomArea(
      {required this.id, required this.title, required this.icon});

  final String id;
  final String title;

  /// La chiave dell'icona scelta da un elenco (`kMenuAreaIcons`).
  final String icon;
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
  const MenuLayout._(this._places, this.areaOrder, this._sections,
      {this.savedAt,
      this.customAreas = const [],
      this.deleted = const <String>{}});

  /// Nessuna disposizione: vale quella del codice.
  static const MenuLayout empty = MenuLayout._({}, [], {});

  /// Quando e' stata salvata (ISO 8601 in UTC), se il file lo dice: serve a
  /// capire quale delle disposizioni di due dispositivi e' la piu' recente.
  final String? savedAt;

  static const _prefsKey = 'menu_layout';

  final Map<String, MenuPlace> _places;

  /// Gli id delle macroaree nell'ordine del file.
  final List<String> areaOrder;
  final Map<String, List<String?>> _sections;

  /// Le macroaree create da chi compone il menu (nome e icona).
  final List<MenuCustomArea> customAreas;

  /// Gli id delle macroaree del codice che sono state eliminate. "Altre voci"
  /// non c'e' mai: e' dove vanno a finire le funzioni senza posto.
  final Set<String> deleted;

  bool get isEmpty =>
      _places.isEmpty && areaOrder.isEmpty && deleted.isEmpty;

  /// La macroarea e' stata eliminata dal file.
  bool isAreaDeleted(String id) => deleted.contains(id);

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
      final custom = <MenuCustomArea>[];
      var rank = 0;
      for (final area in json['areas'] as List) {
        if (area is! Map || area['id'] is! String) continue;
        final id = area['id'] as String;
        if (areaOrder.contains(id)) continue;
        areaOrder.add(id);
        final name = area['title'];
        if (area['custom'] == true && name is String && name.isNotEmpty) {
          final icon = area['icon'];
          custom.add(MenuCustomArea(
              id: id, title: name, icon: icon is String ? icon : ''));
        }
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
      final savedAt = json['savedAt'];
      final deleted = <String>{
        for (final id in (json['deleted'] as List? ?? const []))
          if (id is String && id != 'other' && !areaOrder.contains(id)) id,
      };
      return MenuLayout._(places, areaOrder, sections,
          savedAt: savedAt is String ? savedAt : null,
          customAreas: custom,
          deleted: deleted);
    } catch (_) {
      return null;
    }
  }

  /// La disposizione da usare: quella salvata sul dispositivo se c'e'
  /// (composta dall'app), altrimenti `assets/menu_layout.json`; senza niente o
  /// con un file rovinato vale quella del codice.
  static Future<MenuLayout> load({AssetBundle? bundle}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefsKey);
      final fromDevice = saved == null ? null : tryParse(saved);
      if (fromDevice != null) return fromDevice;
    } catch (_) {}
    try {
      final text =
          await (bundle ?? rootBundle).loadString('assets/menu_layout.json');
      return tryParse(text) ?? empty;
    } catch (_) {
      return empty;
    }
  }

  /// Salva sul dispositivo la disposizione [json] (un file di disposizione).
  static Future<void> save(String json) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, json);
  }

  /// Toglie la disposizione salvata sul dispositivo: torna quella dell'app.
  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKey);
  }
}
