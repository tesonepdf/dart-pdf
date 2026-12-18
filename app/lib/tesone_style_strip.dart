import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:material_ui/material_ui.dart';

/// Sopra la barra in basso: colore, trasparenza e (a mano libera) spessore
/// dello strumento attivo. Ogni strumento ricorda le sue scelte.
class TesoneStyleStrip extends StatelessWidget {
  const TesoneStyleStrip({super.key, required this.session});

  final PdfEditingController session;

  /// Gli strumenti che disegnano: tutti hanno colore, trasparenza e spessore.
  static const _styled = {
    PdfEditTool.ink,
    PdfEditTool.highlight,
    PdfEditTool.rectangle,
    PdfEditTool.ellipse,
    PdfEditTool.line,
    PdfEditTool.arrow,
    PdfEditTool.polyline,
    PdfEditTool.polygon,
    PdfEditTool.cloudPolygon,
  };

  /// La barra dello stile e' visibile con lo strumento o il segno attuale.
  static bool shownFor(PdfEditingController session) =>
      _styled.contains(session.tool) ||
      session.tool == PdfEditTool.eraser ||
      session.markupTool != null;

  static const _colors = <Color>[
    Color(0xFF000000),
    Color(0xFFE53935),
    Color(0xFFFB8C00),
    Color(0xFFFFD100),
    Color(0xFF43A047),
    Color(0xFF1E88E5),
    Color(0xFF8E24AA),
    Color(0xFFFFFFFF),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([session, session.preferences]),
        builder: (context, _) {
          final preferences = session.preferences;
          final scheme = Theme.of(context).colorScheme;
          // la gomma ha solo la sua grandezza: il cerchio sul foglio mostra
          // quello che cancella
          if (session.tool == PdfEditTool.eraser &&
              session.markupTool == null) {
            return Material(
              key: const ValueKey('tesone-style-strip'),
              color: scheme.surface,
              child: _slider('Gomma', preferences.eraserRadius, 2, 40, 1,
                  (v) => '${v.round()}', (v) => preferences.eraserRadius = v),
            );
          }
          if (!_styled.contains(session.tool) && session.markupTool == null) {
            return const SizedBox.shrink();
          }
          return Material(
            key: const ValueKey('tesone-style-strip'),
            color: scheme.surface,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    for (final color in _colors)
                      Expanded(
                        child: InkResponse(
                          onTap: () => session.color = color,
                          child: Container(
                            height: 30,
                            margin: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                width: session.color == color ? 4 : 1,
                                color: session.color == color
                                    ? scheme.primary
                                    : scheme.outline,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                _slider('Trasparenza', 1 - preferences.opacity, 0, 0.9, 0.05,
                    (v) => '${(v * 100).round()}%',
                    (v) => preferences.opacity = 1 - v),
                _slider('Spessore', preferences.strokeWidth, 1, 30, 1,
                    (v) => '${v.round()}',
                    (v) => preferences.strokeWidth = v),
              ],
            ),
          );
        },
      );

  /// Barra con i numeri: si regola con la barra o con meno e piu'.
  Widget _slider(String label, double value, double min, double max,
          double step, String Function(double) show,
          ValueChanged<double> onChanged) =>
      SizedBox(
        height: 40,
        child: Row(
          children: [
            const SizedBox(width: 12),
            SizedBox(width: 84, child: Text(label)),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.remove),
              onPressed: () => onChanged((value - step).clamp(min, max)),
            ),
            Expanded(
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                divisions: ((max - min) / step).round(),
                onChanged: onChanged,
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.add),
              onPressed: () => onChanged((value + step).clamp(min, max)),
            ),
            SizedBox(
              width: 48,
              child: Text(show(value),
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 8),
          ],
        ),
      );
}
