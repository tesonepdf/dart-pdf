import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:material_ui/material_ui.dart';
import 'package:pdf_document/pdf_document.dart';

import 'design/viewer_tokens.dart';
import 'pdf_viewer.dart';
import 'renderer.dart';
import 'theme.dart';

/// Punti PDF in un millimetro.
const double _ptPerMm = 72 / 25.4;

/// Spazio minimo tra due numeri, in pixel dello schermo.
const double _labelGap = 52;

/// Il passo dei numeri in millimetri: 1, 2 o 5 per una potenza di dieci, il
/// piu' piccolo che lascia almeno [_labelGap] pixel dello schermo tra un
/// numero e il successivo, a qualsiasi zoom ([pxPerPt] sono i pixel dello
/// schermo per un punto PDF).
@visibleForTesting
double pdfRulerMajorStepMm(double pxPerPt) {
  final pxPerMm = pxPerPt * _ptPerMm;
  if (!pxPerMm.isFinite || pxPerMm <= 0) return 10;
  final mmForLabel = _labelGap / pxPerMm;
  final power =
      math.pow(10, (math.log(mmForLabel) / math.ln10).floor()).toDouble();
  for (final multiplier in const [1.0, 2.0, 5.0, 10.0]) {
    final step = multiplier * power;
    if (step >= mmForLabel) return step;
  }
  return 10 * power;
}

/// Righelli in millimetri ai bordi della vista, fuori dal foglio.
///
/// Le due bande (in alto e a sinistra) hanno sempre lo stesso spessore in
/// pixel dello schermo, a qualsiasi zoom: a cambiare e' solo la scala delle
/// misure, che segue lo zoom con passi 1/2/5 per una potenza di dieci, cosi'
/// i numeri restano leggibili. La vista e' spostata di una banda in alto e a
/// sinistra, quindi i righelli non coprono mai il foglio e nessuna scritta
/// ci finisce sotto. Gli zeri sono sull'angolo in alto a sinistra della
/// pagina corrente.
class PdfViewerRulers extends StatefulWidget {
  const PdfViewerRulers({
    super.key,
    required this.viewer,
    required this.document,
    required this.child,
    this.topInset = 0,
  });

  /// Spessore delle bande, in pixel dello schermo.
  static const double bandWidth = 22;

  final PdfViewerController viewer;
  final PdfDocument document;

  /// La vista da affiancare ai righelli.
  final Widget child;

  /// Altezza della barra che sta sopra la vista (telefono): la banda alta
  /// si appoggia subito sotto.
  final double topInset;

  @override
  State<PdfViewerRulers> createState() => _PdfViewerRulersState();
}

class _PdfViewerRulersState extends State<PdfViewerRulers> {
  final GlobalKey _boxKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    const band = PdfViewerRulers.bandWidth;
    final theme = PdfViewerTheme.of(context);
    final colors = Theme.of(context).colorScheme;
    final surface = theme.rulerBackground(colors.surface);
    final text = theme.rulerForeground(colors.onSurface);
    return Stack(
      key: _boxKey,
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.only(left: band, top: band),
            child: widget.child,
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('pdf-viewer-rulers'),
                painter: _ViewerRulerPainter(
                  state: this,
                  surfaceColor: surface,
                  textColor: text,
                ),
                size: Size.infinite,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Dove sta la pagina corrente, nelle coordinate di questo widget, e
  /// quanti pixel dello schermo valgono un punto PDF. Null finche' la vista
  /// non e' pronta.
  ({Offset origin, double pxPerPt})? _sheet() {
    final box = _boxKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final document = widget.document;
    if (document.pageCount == 0) return null;
    final index = math.min(math.max(widget.viewer.currentPage, 0), document.pageCount - 1);
    final page = document.page(index);
    final rect = widget.viewer.globalRectOf(index, page.cropBox);
    if (rect == null) return null;
    final size = PdfPageRenderer.pageSize(page);
    if (size.width <= 0 || rect.width <= 0) return null;
    final origin = box.globalToLocal(rect.topLeft);
    final pxPerPt = rect.width / size.width;
    if (!pxPerPt.isFinite || pxPerPt <= 0) return null;
    return (origin: origin, pxPerPt: pxPerPt);
  }
}

class _ViewerRulerPainter extends CustomPainter {
  _ViewerRulerPainter({
    required this.state,
    required this.surfaceColor,
    required this.textColor,
  }) : super(
          repaint: Listenable.merge([
            state.widget.viewer,
            state.widget.viewer.viewportChanges,
          ]),
        );

  final _PdfViewerRulersState state;
  final Color surfaceColor;
  final Color textColor;

  static String _label(double mm, double stepMm) {
    if (stepMm >= 1) return mm.round().toString();
    return mm.toStringAsFixed(stepMm >= 0.1 ? 1 : 2);
  }

  void _paintLabel(Canvas canvas, String label, Offset at,
      {bool vertical = false}) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: textColor.withValues(alpha: 0.85),
          fontSize: 10,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    if (!vertical) {
      painter.paint(canvas, at);
      return;
    }
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(-math.pi / 2);
    painter.paint(canvas, Offset.zero);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    const band = PdfViewerRulers.bandWidth;
    final top = state.widget.topInset;
    if (size.width <= band || size.height <= top + band) return;
    final sheet = state._sheet();
    final fill = Paint()..color = surfaceColor;
    final hairline = Paint()
      ..color = textColor.withValues(alpha: 0.34)
      ..strokeWidth = 1;
    final ticks = Paint()
      ..color = textColor.withValues(alpha: 0.62)
      ..strokeWidth = 1;
    final topBand = Rect.fromLTWH(band, top, size.width - band, band);
    final leftBand =
        Rect.fromLTWH(0, top + band, band, size.height - top - band);
    final corner = Rect.fromLTWH(0, top, band, band);

    canvas
      ..drawRect(topBand, fill)
      ..drawRect(leftBand, fill)
      ..drawRect(corner, fill);

    if (sheet != null) {
      final pxPerPt = sheet.pxPerPt;
      final majorMm = pdfRulerMajorStepMm(pxPerPt);
      final minorMm = majorMm / 5;
      final pxPerMm = pxPerPt * _ptPerMm;

      // a lighter stretch marks where the sheet itself sits
      final document = state.widget.document;
      final page = document.page(math.min(
          math.max(state.widget.viewer.currentPage, 0),
          document.pageCount - 1));
      final pageSize = PdfPageRenderer.pageSize(page);
      final sheetRect = Rect.fromLTWH(sheet.origin.dx, sheet.origin.dy,
          pageSize.width * pxPerPt, pageSize.height * pxPerPt);
      final shade = Paint()..color = textColor.withValues(alpha: 0.10);
      canvas
        ..save()
        ..clipRect(topBand)
        ..drawRect(
            Rect.fromLTRB(topBand.left, topBand.top, sheetRect.left,
                topBand.bottom),
            shade)
        ..drawRect(
            Rect.fromLTRB(sheetRect.right, topBand.top, topBand.right,
                topBand.bottom),
            shade)
        ..restore()
        ..save()
        ..clipRect(leftBand)
        ..drawRect(
            Rect.fromLTRB(
                leftBand.left, leftBand.top, leftBand.right, sheetRect.top),
            shade)
        ..drawRect(
            Rect.fromLTRB(
                leftBand.left, sheetRect.bottom, leftBand.right, leftBand.bottom),
            shade)
        ..restore();

      // top ruler: only the ticks inside the band, so the count stays small
      // however deep the zoom
      canvas
        ..save()
        ..clipRect(topBand);
      final firstX =
          math.max(((band - sheet.origin.dx) / pxPerMm / minorMm).floor(), -2000);
      final lastX = math.min(
          ((size.width - sheet.origin.dx) / pxPerMm / minorMm).ceil(),
          firstX + 4000);
      for (var i = firstX; i <= lastX; i++) {
        final x = sheet.origin.dx + i * minorMm * pxPerMm;
        final major = i % 5 == 0;
        final length = (major ? 9 : 4).toDouble();
        canvas.drawLine(Offset(x, top + band), Offset(x, top + band - length),
            ticks);
        if (major) {
          _paintLabel(canvas, _label(i * minorMm, majorMm),
              Offset(x + 3, top + 3));
        }
      }
      canvas
        ..restore()
        ..save()
        ..clipRect(leftBand);
      final firstY = math.max(
          ((top + band - sheet.origin.dy) / pxPerMm / minorMm).floor(), -2000);
      final lastY = math.min(
          ((size.height - sheet.origin.dy) / pxPerMm / minorMm).ceil(),
          firstY + 4000);
      for (var i = firstY; i <= lastY; i++) {
        final y = sheet.origin.dy + i * minorMm * pxPerMm;
        final major = i % 5 == 0;
        final length = (major ? 9 : 4).toDouble();
        canvas.drawLine(
            Offset(band, y), Offset(band - length, y), ticks);
        if (major) {
          _paintLabel(canvas, _label(i * minorMm, majorMm),
              Offset(3, y - 3),
              vertical: true);
        }
      }
      canvas.restore();
    }

    // the corner hides tick and label fragments from both axes
    canvas
      ..drawRect(corner, fill)
      ..drawLine(Offset(0, top + band), Offset(size.width, top + band),
          hairline)
      ..drawLine(Offset(band, top), Offset(band, size.height), hairline);
    _paintLabel(canvas, 'mm', Offset(3, top + 6));
  }

  @override
  bool shouldRepaint(_ViewerRulerPainter oldDelegate) => true;
}
