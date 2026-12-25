import 'package:material_ui/material_ui.dart';

import 'l10n/app_l10n.dart';
import 'ocr_fast.dart';
import 'ocr_status.dart';
import 'ocr_status_label.dart';

/// Compact app-bar indicator for a running background OCR job: a spinner that
/// keeps turning so the job visibly stays alive between updates, a short
/// label, a cancel button, and a progress bar along the chip's bottom edge
/// (determinate when the job knows how far along it is, sweeping otherwise).
class OcrStatusChip extends StatelessWidget {
  const OcrStatusChip(
      {super.key,
      required this.status,
      required this.onCancel,
      this.fast = false});

  /// Veloce (rosso) invece di lento (verde).
  final bool fast;

  /// The running job's progress.
  final OcrJobStatus status;

  /// Asks the job to stop.
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final background = fast ? Colors.red.shade700 : Colors.green.shade700;
    const foreground = Colors.white;
    final fraction = status.fraction;
    return Tooltip(
      message: appL10n(context).editorOcrTooltip(status.title),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          key: const ValueKey('ocr-status-chip'),
          color: background,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        key: ValueKey('ocr-status-spinner'),
                        strokeWidth: 2,
                        color: foreground,
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Il nome dell'OCR al lavoro, che cambia a meta' pagina.
                    ValueListenableBuilder<String>(
                      valueListenable: FastOcr.engine,
                      builder: (context, engine, _) => Text(
                        status.phase != OcrPhase.recognising
                            ? ocrStatusLabel(appL10n(context), status)
                            // Con una pagina sola niente "1/1".
                            : status.pageCount > 1
                                ? '$engine ${status.page}/${status.pageCount}'
                                : '$engine…',
                        style: const TextStyle(
                          fontSize: 12,
                          color: foreground,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('ocr-status-cancel'),
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      color: foreground,
                      icon: const Icon(Icons.close),
                      tooltip: appL10n(context).editorCancelOcr,
                      onPressed: onCancel,
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: fraction == null
                    ? const LinearProgressIndicator(
                        key: ValueKey('ocr-status-progress'),
                        minHeight: 3,
                        backgroundColor: Colors.transparent,
                        color: foreground,
                      )
                    : TweenAnimationBuilder<double>(
                        // Ease between updates so page steps glide instead
                        // of jump.
                        tween: Tween<double>(end: fraction),
                        duration: const Duration(milliseconds: 300),
                        builder: (context, value, _) => LinearProgressIndicator(
                          key: const ValueKey('ocr-status-progress'),
                          value: value,
                          minHeight: 3,
                          backgroundColor: Colors.transparent,
                        color: foreground,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
