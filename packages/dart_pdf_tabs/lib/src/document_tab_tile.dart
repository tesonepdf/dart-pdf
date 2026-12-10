import 'package:material_ui/material_ui.dart';

import 'document_tabs_labels.dart';
import 'document_tabs_overview.dart';
import 'middle_ellipsis_text.dart';

/// A selectable document tile. Hosts provide the preview content and actions.
class DocumentTabTile extends StatelessWidget {
  const DocumentTabTile({
    super.key,
    required this.title,
    required this.active,
    required this.dirty,
    required this.preview,
    required this.labels,
    required this.onTap,
    required this.onClose,
    this.selection,
    this.onContextMenu,
  });

  final String title;
  final bool active;
  final bool dirty;
  final Widget preview;
  final DocumentTabsLabels labels;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final DocumentTabTileSelection? selection;
  final ValueChanged<Offset>? onContextMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selecting = selection?.selecting ?? false;
    final checked = selection?.checked ?? false;
    final highlighted = selecting ? checked : active;
    return Material(
      key: const ValueKey('mobile-tab-tile'),
      color: active ? scheme.secondaryContainer : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: highlighted ? scheme.primary : scheme.outlineVariant,
          width: highlighted ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: selecting ? selection!.toggle : onTap,
        onSecondaryTapUp: onContextMenu == null || selecting
            ? null
            : (details) => onContextMenu!(details.globalPosition),
        onLongPress: selection != null
            ? selection!.toggle
            : onContextMenu == null
                ? null
                : () {
                    final box = context.findRenderObject() as RenderBox?;
                    if (box == null || !box.hasSize) return;
                    onContextMenu!(
                      box.localToGlobal(box.size.center(Offset.zero)),
                    );
                  },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                child: preview,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 4, 6),
              child: Row(
                children: [
                  if (dirty)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(Icons.circle, size: 8, color: scheme.primary),
                    ),
                  Expanded(
                    child: MiddleEllipsisText(
                      title.isEmpty ? labels.untitled : title,
                      hidePdfExtension: title.isNotEmpty,
                      style: TextStyle(
                        fontWeight:
                            active ? FontWeight.w600 : FontWeight.normal,
                        color: active
                            ? scheme.onSecondaryContainer
                            : scheme.onSurface,
                      ),
                    ),
                  ),
                  if (selecting)
                    SizedBox.square(
                      dimension: 32,
                      child: Checkbox(
                        key: const ValueKey('mobile-tab-tile-checkbox'),
                        value: checked,
                        visualDensity: VisualDensity.compact,
                        onChanged: (_) => selection!.toggle(),
                      ),
                    )
                  else
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: labels.closeTab,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints.tightFor(width: 32, height: 32),
                      onPressed: onClose,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
