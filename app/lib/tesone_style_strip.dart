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
          if (!_styled.contains(session.tool) && session.markupTool == null) {
            return const SizedBox.shrink();
          }
          final preferences = session.preferences;
          final scheme = Theme.of(context).colorScheme;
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
                _slider('Trasparenza', 1 - preferences.opacity, 0, 0.9,
                    (v) => preferences.opacity = 1 - v),
                _slider('Spessore', preferences.strokeWidth, 1, 30,
                    (v) => preferences.strokeWidth = v),
              ],
            ),
          );
        },
      );

  Widget _slider(String label, double value, double min, double max,
          ValueChanged<double> onChanged) =>
      SizedBox(
        height: 34,
        child: Row(
          children: [
            const SizedBox(width: 12),
            SizedBox(width: 96, child: Text(label)),
            Expanded(
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                onChanged: onChanged,
              ),
            ),
          ],
        ),
      );
}
