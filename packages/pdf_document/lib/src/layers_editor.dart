part of 'editor.dart';

/// Mostrare e nascondere i livelli (gruppi di contenuto opzionale).
extension PdfLayerEditing on PdfEditor {
  /// Mostra o nasconde i livelli in [states] (chiave: l'oggetto del livello,
  /// [PdfLayer.reference]; valore: vero per mostrarlo). I livelli che non
  /// esistono o che hanno gia' quello stato non cambiano.
  ///
  /// Si scrive nella configurazione predefinita (`/OCProperties /D`: `/ON` e
  /// `/OFF`), la stessa che legge il disegno, quindi cambia insieme il disegno
  /// delle pagine, il testo che si puo' selezionare e copiare, e la stampa.
  /// Tocca tutte le pagine: un livello puo' stare in ognuna.
  void setLayersVisible(Map<CosReference, bool> states) {
    if (states.isEmpty) return;
    final cos = document.cos;
    final properties = cos.resolve(document.catalog['OCProperties']);
    if (properties is! CosDictionary) return;

    final current = <CosReference, bool>{
      for (final layer in PdfLayers.of(document)) layer.reference: layer.visible,
    };
    var changed = false;
    for (final entry in states.entries) {
      final was = current[entry.key];
      if (was == null || was == entry.value) continue;
      current[entry.key] = entry.value;
      changed = true;
    }
    if (!changed) return;

    final existing = cos.resolve(properties['D']);
    final CosDictionary config;
    if (existing is CosDictionary) {
      config = existing;
    } else {
      config = CosDictionary();
      properties['D'] = config;
    }
    config['ON'] = CosArray([
      for (final entry in current.entries)
        if (entry.value) entry.key,
    ]);
    config['OFF'] = CosArray([
      for (final entry in current.entries)
        if (!entry.value) entry.key,
    ]);

    // Si riscrive l'oggetto che contiene davvero la configurazione: lei se e'
    // indiretta, altrimenti chi la contiene.
    final CosObject owner;
    if (identical(existing, config) && cos.referenceTo(config) != null) {
      owner = config;
    } else if (cos.referenceTo(properties) != null) {
      owner = properties;
    } else {
      owner = document.catalog;
    }
    _updater.markChanged(owner);
    _impact.add(visual: null, content: null);
  }
}
