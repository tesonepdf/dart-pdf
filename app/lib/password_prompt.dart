import 'package:dart_pdf_editor/dart_pdf_editor.dart' show showPdfDialog;
import 'package:material_ui/material_ui.dart';

/// Chiede la password di un PDF protetto. Restituisce il testo scritto, o null
/// se si annulla. [wrong] avvisa che la password provata prima non era giusta.
Future<String?> askPdfPassword(
  BuildContext context, {
  required String name,
  bool wrong = false,
}) =>
    showPdfDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PdfPasswordDialog(name: name, wrong: wrong),
    );

/// Il nome della copia senza password: "documento (senza password).pdf".
String decryptedTabTitle(String title) {
  var stem = title.trim();
  if (stem.toLowerCase().endsWith('.pdf')) {
    stem = stem.substring(0, stem.length - 4).trim();
  }
  if (stem.isEmpty) stem = 'documento';
  return '$stem (senza password).pdf';
}

class _PdfPasswordDialog extends StatefulWidget {
  const _PdfPasswordDialog({required this.name, required this.wrong});

  final String name;
  final bool wrong;

  @override
  State<_PdfPasswordDialog> createState() => _PdfPasswordDialogState();
}

class _PdfPasswordDialogState extends State<_PdfPasswordDialog> {
  final _controller = TextEditingController();
  bool _hidden = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const ValueKey('pdf-password-dialog'),
        title: const Text('PDF protetto da password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Scrivi la password per aprire ${widget.name}.'),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('pdf-password-field'),
              controller: _controller,
              autofocus: true,
              obscureText: _hidden,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Password',
                errorText: widget.wrong ? 'Password non corretta' : null,
                suffixIcon: IconButton(
                  tooltip: _hidden ? 'Mostra' : 'Nascondi',
                  icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('pdf-password-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Annulla'),
          ),
          FilledButton(
            key: const ValueKey('pdf-password-open'),
            onPressed: _submit,
            child: const Text('Apri'),
          ),
        ],
      );
}
