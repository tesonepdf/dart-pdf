part of 'editor.dart';

/// Ritagliare la parte visibile di una pagina.
extension PdfPageCropping on PdfEditor {
  /// Porta l'area visibile (/CropBox) di ogni pagina di [boxes] al rettangolo
  /// dato, nello spazio proprio della pagina, **non ruotato** (come
  /// [PdfPage.cropBox]). Il rettangolo si limita all'area visibile di prima:
  /// ritagliare non puo' allargare. Il contenuto non si riscrive: quello che
  /// resta fuori vista e' solo nascosto. Le pagine il cui rettangolo e'
  /// invalido (meno di un punto per lato) o uguale a quello di prima non si
  /// toccano. Torna gli indici delle pagine cambiate.
  List<int> cropPages(Map<int, PdfRect> boxes) {
    final count = document.pageCount;
    for (final i in boxes.keys) {
      RangeError.checkValidIndex(i, null, 'boxes', count);
    }
    const epsilon = 1e-3;
    final changed = <int>[];
    for (final entry in boxes.entries) {
      final page = document.page(entry.key);
      final from = page.cropBox;
      final to = entry.value.intersect(from);
      if (!(to.width >= 1) || !(to.height >= 1)) continue;
      if ((to.left - from.left).abs() < epsilon &&
          (to.bottom - from.bottom).abs() < epsilon &&
          (to.right - from.right).abs() < epsilon &&
          (to.top - from.top).abs() < epsilon) {
        continue;
      }
      final dict = page.dict;
      dict['CropBox'] = _rectArray(to);
      _updater.markChanged(dict);
      changed.add(entry.key);
    }
    if (changed.isEmpty) return changed;
    document.invalidatePageCache();
    _markContent(changed);
    return changed;
  }
}
