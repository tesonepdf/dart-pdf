import 'package:pdf_cos/pdf_cos.dart';

import 'document.dart';

/// Un livello (gruppo di contenuto opzionale, OCG) di un documento, con il
/// fatto che sia mostrato o nascosto.
final class PdfLayer {
  const PdfLayer({
    required this.reference,
    required this.name,
    required this.visible,
    this.depth = 0,
  });

  /// L'oggetto del livello: e' quello che le pagine nominano in `/OC`.
  final CosReference reference;

  /// Il nome scritto nel file; vuoto se il livello non ne ha uno.
  final String name;

  /// Vero se il livello e' mostrato.
  final bool visible;

  /// Quanto il livello e' annidato nell'albero `/Order` (0 = primo livello).
  final int depth;
}

/// Legge i livelli di un documento.
abstract final class PdfLayers {
  static const int _maxDepth = 16;

  /// I livelli di [document], nell'ordine dell'albero `/Order` della
  /// configurazione predefinita (poi quelli che l'albero non nomina, nell'ordine
  /// di `/OCGs`). Lo stato mostrato/nascosto e' quello che usano sia il
  /// disegno sia l'estrazione del testo: `/BaseState`, `/ON` e `/OFF`.
  /// Vuota se il documento non ha livelli.
  static List<PdfLayer> of(PdfDocument document) {
    final cos = document.cos;
    final properties = cos.resolve(document.catalog['OCProperties']);
    if (properties is! CosDictionary) return const [];

    final names = <CosReference, String>{};
    final groups = cos.resolve(properties['OCGs']);
    if (groups is CosArray) {
      for (final item in groups.items) {
        if (item is! CosReference) continue;
        final group = cos.resolve(item);
        if (group is! CosDictionary) continue;
        final name = cos.resolve(group['Name']);
        names.putIfAbsent(item, () => name is CosString ? name.text : '');
      }
    }
    if (names.isEmpty) return const [];

    final configuration = cos.resolve(properties['D']);
    final config =
        configuration is CosDictionary ? configuration : CosDictionary();
    final base = cos.resolve(config['BaseState']) != const CosName('OFF');
    final on = _references(cos, config['ON']);
    final off = _references(cos, config['OFF']);
    bool visible(CosReference ref) {
      if (off.contains(ref)) return false;
      if (on.contains(ref)) return true;
      return base;
    }

    final result = <PdfLayer>[];
    final seen = <CosReference>{};
    void add(CosReference ref, int depth) {
      if (!seen.add(ref)) return;
      result.add(PdfLayer(
        reference: ref,
        name: names[ref] ?? '',
        visible: visible(ref),
        depth: depth,
      ));
    }

    void walk(CosObject? raw, int depth) {
      if (depth > _maxDepth) return;
      final array = cos.resolve(raw);
      if (array is! CosArray) return;
      for (final item in array.items) {
        final resolved = cos.resolve(item);
        if (resolved is CosArray) {
          walk(resolved, depth + 1);
        } else if (item is CosReference && names.containsKey(item)) {
          add(item, depth);
        }
      }
    }

    walk(config['Order'], 0);
    for (final ref in names.keys) {
      add(ref, 0);
    }
    return result;
  }

  static Set<CosReference> _references(CosDocument cos, CosObject? raw) {
    final array = cos.resolve(raw);
    if (array is! CosArray) return <CosReference>{};
    return {
      for (final item in array.items)
        if (item is CosReference) item,
    };
  }
}
