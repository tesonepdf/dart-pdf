import 'package:material_ui/material_ui.dart';
import 'package:pdf_document/pdf_document.dart';

import 'design/editor_presenter.dart';

/// Quello che [showPdfPageResizeDialog] restituisce: la misura nuova della
/// pagina in punti, come e' mostrata, e come si adatta il contenuto.
typedef PdfPageResizeRequest = ({
  double width,
  double height,
  PdfPageResizeMode mode,
});

/// Chiede la misura nuova della pagina - una carta standard in verticale o
/// in orizzontale, oppure larghezza x altezza libere in mm, cm, pollici o
/// punti - e se il contenuto si scala per adattarsi o resta della sua misura.
/// Restituisce null se si annulla.
///
/// [width] x [height] (punti, come la pagina e' mostrata) riempiono i campi:
/// la misura della pagina di partenza. [pageCount] e' quante pagine cambiano,
/// per il titolo. Il risultato si passa a [PdfEditingController.resizePages].
Future<PdfPageResizeRequest?> showPdfPageResizeDialog(
  BuildContext context, {
  required double width,
  required double height,
  int pageCount = 1,
}) =>
    pdfPresentDialog<PdfPageResizeRequest>(
      context,
      builder: (context) => _PdfPageResizeDialog(
        width: width,
        height: height,
        pageCount: pageCount,
      ),
    );

/// Le carte offerte, in verticale; [custom] e' la misura libera.
enum _Paper {
  a3('A3', PdfPageSize.a3),
  a4('A4', PdfPageSize.a4),
  a5('A5', PdfPageSize.a5),
  letter('Letter', PdfPageSize.letter),
  legal('Legal', PdfPageSize.legal),
  tabloid('Tabloid', PdfPageSize.tabloid),
  custom('', null);

  const _Paper(this.name, this.size);

  /// Il nome proprio della carta (non si traduce, come "A4").
  final String name;
  final PdfPageSize? size;

  /// La carta che [width] x [height] (in un verso o nell'altro) e' davvero,
  /// o [custom]. Entro mezzo punto: i file arrotondano le A in un modo o
  /// nell'altro.
  static _Paper matching(double width, double height) {
    final short = width < height ? width : height;
    final long = width < height ? height : width;
    for (final paper in values) {
      final size = paper.size;
      if (size == null) continue;
      if ((size.width - short).abs() < 0.5 &&
          (size.height - long).abs() < 0.5) {
        return paper;
      }
    }
    return custom;
  }
}

enum _Unit {
  mm('mm', 72 / 25.4, 1),
  cm('cm', 72 / 2.54, 2),
  inch('in', 72, 2),
  pt('pt', 1, 1);

  const _Unit(this.symbol, this.points, this.decimals);

  final String symbol;

  /// Punti in un'unita'.
  final double points;

  /// Decimali scritti quando una misura va in un campo.
  final int decimals;

  String format(double pts) {
    var s = (pts / points).toStringAsFixed(decimals);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return s;
  }
}

class _PdfPageResizeDialog extends StatefulWidget {
  const _PdfPageResizeDialog({
    required this.width,
    required this.height,
    required this.pageCount,
  });

  final double width;
  final double height;
  final int pageCount;

  @override
  State<_PdfPageResizeDialog> createState() => _PdfPageResizeDialogState();
}

class _PdfPageResizeDialogState extends State<_PdfPageResizeDialog> {
  late _Paper _paper = _Paper.matching(widget.width, widget.height);
  late bool _landscape = widget.width > widget.height;
  _Unit _unit = _Unit.mm;
  var _mode = PdfPageResizeMode.scaleToFit;
  late final _widthField =
      TextEditingController(text: _unit.format(widget.width));
  late final _heightField =
      TextEditingController(text: _unit.format(widget.height));
  bool _invalid = false;

  bool get _it => Localizations.localeOf(context).languageCode == 'it';

  @override
  void dispose() {
    _widthField.dispose();
    _heightField.dispose();
    super.dispose();
  }

  double? _parse(TextEditingController field) {
    final value = double.tryParse(field.text.trim().replaceAll(',', '.'));
    if (value == null || !value.isFinite || value <= 0) return null;
    return value * _unit.points;
  }

  /// Scrive la misura di una carta nei campi, nel verso scelto.
  void _applyPaper() {
    final size = _paper.size;
    if (size == null) return;
    final oriented = _landscape ? size.landscape : size.portrait;
    _widthField.text = _unit.format(oriented.width);
    _heightField.text = _unit.format(oriented.height);
  }

  /// Una misura scritta a mano sceglie la carta (e il verso) che per caso e'.
  void _onFieldEdited() {
    final width = _parse(_widthField);
    final height = _parse(_heightField);
    setState(() {
      _invalid = false;
      if (width == null || height == null) {
        _paper = _Paper.custom;
        return;
      }
      _paper = _Paper.matching(width, height);
      if (width != height) _landscape = width > height;
    });
  }

  void _setUnit(_Unit unit) {
    final width = _parse(_widthField);
    final height = _parse(_heightField);
    setState(() {
      _unit = unit;
      if (width != null) _widthField.text = unit.format(width);
      if (height != null) _heightField.text = unit.format(height);
    });
  }

  void _submit() {
    final width = _parse(_widthField);
    final height = _parse(_heightField);
    // 14400 punti (200 pollici) e' il tetto della misura di una pagina
    if (width == null || height == null || width > 14400 || height > 14400) {
      setState(() => _invalid = true);
      return;
    }
    // una carta si usa esatta, non arrotondata come nei campi
    final size = _paper.size;
    if (size != null) {
      final oriented = _landscape ? size.landscape : size.portrait;
      Navigator.of(context)
          .pop((width: oriented.width, height: oriented.height, mode: _mode));
      return;
    }
    Navigator.of(context).pop((width: width, height: height, mode: _mode));
  }

  @override
  Widget build(BuildContext context) {
    final it = _it;
    const keyboard = TextInputType.numberWithOptions(decimal: true);
    return AlertDialog(
      key: const ValueKey('pdf-page-resize-dialog'),
      title: Text(widget.pageCount == 1
          ? (it ? 'Ridimensiona la pagina' : 'Resize page')
          : (it
              ? 'Ridimensiona ${widget.pageCount} pagine'
              : 'Resize ${widget.pageCount} pages')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(it ? 'Carta' : 'Paper'),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final paper in _Paper.values)
                ChoiceChip(
                  key: ValueKey('pdf-page-resize-paper-${paper.name}'),
                  label: Text(paper == _Paper.custom
                      ? (it ? 'Misura libera' : 'Custom')
                      : paper.name),
                  selected: _paper == paper,
                  onSelected: (_) => setState(() {
                    _paper = paper;
                    _invalid = false;
                    _applyPaper();
                  }),
                ),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              ChoiceChip(
                key: const ValueKey('pdf-page-resize-portrait'),
                label: Text(it ? 'Verticale' : 'Portrait'),
                selected: !_landscape,
                onSelected: (_) => setState(() {
                  _landscape = false;
                  _applyPaper();
                }),
              ),
              ChoiceChip(
                key: const ValueKey('pdf-page-resize-landscape'),
                label: Text(it ? 'Orizzontale' : 'Landscape'),
                selected: _landscape,
                onSelected: (_) => setState(() {
                  _landscape = true;
                  _applyPaper();
                }),
              ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('pdf-page-resize-width'),
                  controller: _widthField,
                  keyboardType: keyboard,
                  onChanged: (_) => _onFieldEdited(),
                  decoration: InputDecoration(
                      labelText: it ? 'Larghezza' : 'Width'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const ValueKey('pdf-page-resize-height'),
                  controller: _heightField,
                  keyboardType: keyboard,
                  onChanged: (_) => _onFieldEdited(),
                  decoration:
                      InputDecoration(labelText: it ? 'Altezza' : 'Height'),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final unit in _Unit.values)
                ChoiceChip(
                  key: ValueKey('pdf-page-resize-unit-${unit.symbol}'),
                  label: Text(unit.symbol),
                  selected: _unit == unit,
                  onSelected: (_) => _setUnit(unit),
                ),
            ]),
            if (_invalid)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  it
                      ? 'Scrivi misure maggiori di zero e al massimo 5080 mm.'
                      : 'Enter sizes above zero and at most 5080 mm.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            Text(it ? 'Contenuto' : 'Content'),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              ChoiceChip(
                key: const ValueKey('pdf-page-resize-scale'),
                label: Text(it ? 'Adatta al foglio' : 'Scale to fit'),
                selected: _mode == PdfPageResizeMode.scaleToFit,
                onSelected: (_) =>
                    setState(() => _mode = PdfPageResizeMode.scaleToFit),
              ),
              ChoiceChip(
                key: const ValueKey('pdf-page-resize-keep'),
                label: Text(it ? 'Mantieni la misura' : 'Keep size'),
                selected: _mode == PdfPageResizeMode.keepContentSize,
                onSelected: (_) =>
                    setState(() => _mode = PdfPageResizeMode.keepContentSize),
              ),
            ]),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('pdf-page-resize-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(it ? 'Annulla' : 'Cancel'),
        ),
        TextButton(
          key: const ValueKey('pdf-page-resize-ok'),
          onPressed: _submit,
          child: Text(it ? 'Ridimensiona' : 'Resize'),
        ),
      ],
    );
  }
}
