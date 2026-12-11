import 'package:material_ui/material_ui.dart';

import 'design/editor_presenter.dart';

/// Legge un ordine scritto come "3, 1, 2, 5-7": numeri di pagina da uno
/// separati da virgola, punto e virgola o spazio, con intervalli col trattino
/// anche all'indietro ("7-5"). Restituisce gli indici da zero nell'ordine
/// scritto, o null se il testo e' vuoto o non valido.
List<int>? parsePageSequence(String text) {
  final parts = text.split(RegExp(r'[,;\s]+')).where((p) => p.isNotEmpty);
  final result = <int>[];
  for (final part in parts) {
    final range = RegExp(r'^(\d+)\s*[-–]\s*(\d+)$').firstMatch(part);
    if (range != null) {
      final from = int.parse(range.group(1)!);
      final to = int.parse(range.group(2)!);
      if (from < 1 || to < 1) return null;
      final step = from <= to ? 1 : -1;
      for (var n = from; n != to + step; n += step) {
        result.add(n - 1);
      }
      continue;
    }
    final single = int.tryParse(part);
    if (single == null || single < 1) return null;
    result.add(single - 1);
  }
  return result.isEmpty ? null : result;
}

/// Il risultato di [showPdfManualOrderDialog]: le pagine (indici da zero,
/// crescenti) e le stesse pagine nell'ordine scritto.
typedef PdfManualOrder = ({List<int> pages, List<int> sequence});

/// Chiede il nuovo ordine di [pages] (indici da zero) scritto a mano, per
/// esempio "3, 1, 2, 5-7". Il testo deve nominare tutte e sole quelle pagine,
/// una volta ciascuna; l'anteprima mostra l'ordine capito. Restituisce null se
/// si annulla.
Future<PdfManualOrder?> showPdfManualOrderDialog(
  BuildContext context, {
  required List<int> pages,
}) {
  final sorted = ({...pages}.toList()..sort());
  return pdfPresentDialog<PdfManualOrder>(
    context,
    builder: (context) => _ManualOrderDialog(pages: sorted),
  );
}

class _ManualOrderDialog extends StatefulWidget {
  const _ManualOrderDialog({required this.pages});

  final List<int> pages;

  @override
  State<_ManualOrderDialog> createState() => _ManualOrderDialogState();
}

class _ManualOrderDialogState extends State<_ManualOrderDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// L'ordine scritto, se e' una permutazione esatta delle pagine in gioco.
  List<int>? get _sequence {
    final typed = parsePageSequence(_text.text);
    if (typed == null || typed.length != widget.pages.length) return null;
    if (typed.toSet().length != typed.length ||
        !widget.pages.toSet().containsAll(typed)) {
      return null;
    }
    for (var i = 0; i < typed.length; i++) {
      if (typed[i] != widget.pages[i]) return typed;
    }
    return null; // uguale a prima: niente da fare
  }

  String _list(List<int> indices) {
    final numbers = [for (final i in indices) '${i + 1}'];
    if (numbers.length <= 16) return numbers.join(', ');
    return '${numbers.take(15).join(', ')}, …, ${numbers.last}';
  }

  void _submit() {
    final sequence = _sequence;
    if (sequence == null) return;
    Navigator.of(context).pop((pages: widget.pages, sequence: sequence));
  }

  @override
  Widget build(BuildContext context) {
    final it = Localizations.localeOf(context).languageCode == 'it';
    final sequence = _sequence;
    final typed = _text.text.trim();
    final String note;
    if (sequence != null) {
      note = (it ? 'Nuovo ordine: ' : 'New order: ') + _list(sequence);
    } else if (typed.isEmpty) {
      note = it ? 'Scrivi il nuovo ordine.' : 'Type the new order.';
    } else if (parsePageSequence(typed) != null &&
        parsePageSequence(typed)!.length == widget.pages.length &&
        parsePageSequence(typed)!.toSet().containsAll(widget.pages)) {
      note = it ? 'L\'ordine non cambia.' : 'The order does not change.';
    } else {
      note = it
          ? 'Scrivi tutte e sole le ${widget.pages.length} pagine, una volta ciascuna.'
          : 'Type exactly the ${widget.pages.length} pages, each once.';
    }
    return AlertDialog(
      key: const ValueKey('pdf-manual-order-dialog'),
      title: Text(it ? 'Riordina a mano' : 'Reorder by hand'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('pdf-manual-order-field'),
              controller: _text,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                isDense: true,
                labelText: it
                    ? 'Pagine nel nuovo ordine (${_list(widget.pages)})'
                    : 'Pages in the new order (${_list(widget.pages)})',
                helperText: it
                    ? 'Per esempio 3, 1, 2, 5-7'
                    : 'For example 3, 1, 2, 5-7',
              ),
            ),
            const SizedBox(height: 12),
            Text(note,
                key: const ValueKey('pdf-manual-order-preview'),
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('pdf-manual-order-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(it ? 'Annulla' : 'Cancel'),
        ),
        TextButton(
          key: const ValueKey('pdf-manual-order-confirm'),
          onPressed: sequence == null ? null : _submit,
          child: Text(it ? 'Riordina' : 'Reorder'),
        ),
      ],
    );
  }
}
