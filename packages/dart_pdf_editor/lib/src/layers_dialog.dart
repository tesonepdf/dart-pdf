import 'package:material_ui/material_ui.dart';
import 'package:pdf_document/pdf_document.dart';

import 'design/editor_presenter.dart';
import 'editing/editing_controller.dart';

/// Mostra i livelli del documento, ognuno con un interruttore per mostrarlo o
/// nasconderlo. Il cambio e' subito una modifica del documento (annullabile):
/// vale per il disegno, per il testo che si seleziona e si copia e per la
/// stampa, che prendono solo i livelli mostrati.
///
/// Si chiude con "Chiudi". Il dialogo segue [controller], quindi resta giusto
/// anche dopo un annulla o un ripristina fatto altrove.
Future<void> showPdfLayersDialog(
  BuildContext context,
  PdfEditingController controller,
) =>
    pdfPresentDialog<void>(
      context,
      builder: (context) => _PdfLayersDialog(controller: controller),
    );

class _PdfLayersDialog extends StatelessWidget {
  const _PdfLayersDialog({required this.controller});

  final PdfEditingController controller;

  @override
  Widget build(BuildContext context) {
    final it = Localizations.localeOf(context).languageCode == 'it';
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final layers = controller.layers;
        final allShown = layers.every((layer) => layer.visible);
        final allHidden = layers.every((layer) => !layer.visible);
        return AlertDialog(
          key: const ValueKey('pdf-layers-dialog'),
          title: Text(it ? 'Livelli' : 'Layers'),
          content: SizedBox(
            width: 380,
            child: layers.isEmpty
                ? Text(it
                    ? 'Questo documento non ha livelli.'
                    : 'This document has no layers.')
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        it
                            ? 'La stampa e la copia del testo usano solo i '
                                'livelli mostrati.'
                            : 'Printing and copying text use only the '
                                'layers that are shown.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: layers.length,
                          itemBuilder: (context, index) {
                            final layer = layers[index];
                            return SwitchListTile(
                              key: ValueKey('pdf-layer-$index'),
                              dense: true,
                              contentPadding: EdgeInsetsDirectional.only(
                                start: 8.0 + 20.0 * layer.depth,
                                end: 0,
                              ),
                              title: Text(
                                layer.name.isEmpty
                                    ? (it
                                        ? 'Livello ${index + 1}'
                                        : 'Layer ${index + 1}')
                                    : layer.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                              value: layer.visible,
                              onChanged: (value) =>
                                  controller.setLayerVisible(layer, value),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
          actions: [
            if (layers.isNotEmpty) ...[
              TextButton(
                key: const ValueKey('pdf-layers-show-all'),
                onPressed: allShown
                    ? null
                    : () => controller.setAllLayersVisible(true),
                child: Text(it ? 'Mostra tutti' : 'Show all'),
              ),
              TextButton(
                key: const ValueKey('pdf-layers-hide-all'),
                onPressed: allHidden
                    ? null
                    : () => controller.setAllLayersVisible(false),
                child: Text(it ? 'Nascondi tutti' : 'Hide all'),
              ),
            ],
            TextButton(
              key: const ValueKey('pdf-layers-close'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(it ? 'Chiudi' : 'Close'),
            ),
          ],
        );
      },
    );
  }
}
