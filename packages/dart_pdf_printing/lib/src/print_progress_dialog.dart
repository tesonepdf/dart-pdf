import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/print_l10n.dart';

typedef PrintProgressState = ({
  int completed,
  int total,
  bool spooling,
});

/// Modal dialog shown while pages are prepared and spooled for printing.
///
/// [progress] carries the current phase and its `(completed, total)` count, or
/// null before the first page.
class PrintProgressDialog extends StatelessWidget {
  const PrintProgressDialog({super.key, required this.progress});

  /// The current phase and page count, or null before rendering.
  final ValueListenable<PrintProgressState?> progress;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(printL10n(context).printDlgTitle),
      content: ValueListenableBuilder<PrintProgressState?>(
        valueListenable: progress,
        builder: (context, value, _) {
          final completed = value?.completed ?? 0;
          final total = value?.total ?? 0;
          final fraction = total > 0 ? completed / total : null;
          final message = total == 0 ||
                  (value != null && value.spooling && completed == 0)
              ? printL10n(context).printDlgPreparing
              : value!.spooling
                  ? printL10n(context)
                      .printOptionsSheetOf(completed, total)
                  : printL10n(context).printDlgRendering(completed, total);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(message),
              const SizedBox(height: 16),
              LinearProgressIndicator(
                  key: const ValueKey('print-progress-bar'), value: fraction),
            ],
          );
        },
      ),
    );
  }
}
