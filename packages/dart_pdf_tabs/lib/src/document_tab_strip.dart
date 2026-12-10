import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'document_tabs.dart';
import 'document_tabs_labels.dart';

const double documentTabStripHeight = 42;
const double documentTabMaxWidth = 240;
const double documentTabMinWidth = 56;
const double documentTabCloseHideWidth = 100;
const Duration documentTabResizeDuration = Duration(milliseconds: 150);

/// Scroll position, close-streak width hold, and measured strip geometry.
class DocumentTabStripController extends ChangeNotifier {
  final ScrollController scrollController = ScrollController();
  bool _hovered = false;
  double? _heldTabWidth;
  double _lastNaturalTabWidth = 0;
  double _lastRenderedTabWidth = 0;
  double _lastRenderedTabsWidth = 0;

  bool get isHovered => _hovered;
  double get lastNaturalTabWidth => _lastNaturalTabWidth;
  double get lastRenderedTabWidth => _lastRenderedTabWidth;
  double get lastRenderedTabsWidth => _lastRenderedTabsWidth;

  void holdWidthAfterClose() {
    if (_hovered && _lastNaturalTabWidth > 0) {
      _heldTabWidth ??= _lastNaturalTabWidth;
    }
  }

  void clearWidthHold() {
    if (_heldTabWidth == null) return;
    _heldTabWidth = null;
    notifyListeners();
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    _hovered = value;
    if (!value) _heldTabWidth = null;
    notifyListeners();
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }
}

/// Chrome-style equal-share tab strip. Hosts provide tab chrome and keep
/// application-specific drag, localization, and close behavior in
/// [tabBuilder] and callbacks.
class DocumentTabStrip<T extends DocumentTabEntry> extends StatefulWidget {
  const DocumentTabStrip({
    super.key,
    required this.tabs,
    required this.controller,
    required this.labels,
    required this.tabBuilder,
    required this.onReorder,
    required this.onOpenTab,
    required this.onViewAllTabs,
    this.externalGap,
    this.insertionIndex,
  });

  final List<T> tabs;
  final DocumentTabStripController controller;
  final DocumentTabsLabels labels;
  final Widget Function(BuildContext context, int index, double width)
      tabBuilder;
  final void Function(int oldIndex, int newIndex) onReorder;
  final VoidCallback onOpenTab;
  final VoidCallback onViewAllTabs;
  final int? externalGap;
  final int? insertionIndex;
  @override
  State<DocumentTabStrip<T>> createState() => _DocumentTabStripState<T>();
}

class _DocumentTabStripState<T extends DocumentTabEntry>
    extends State<DocumentTabStrip<T>> {
  static const double _buttonWidth = 40;
  static const double _listPadding = 8;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _buildStrip(context),
    );
  }

  Widget _buildStrip(BuildContext context) => SizedBox(
        height: documentTabStripHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxTabsWidth = (constraints.maxWidth - _buttonWidth * 2)
                .clamp(0.0, double.infinity)
                .toDouble();
            final natural = _tabWidth(maxTabsWidth - _listPadding);
            final controller = widget.controller;
            controller._lastNaturalTabWidth = natural;
            final tabWidth = controller._heldTabWidth == null
                ? natural
                : math.min(controller._heldTabWidth!, natural);
            controller._lastRenderedTabWidth = tabWidth;
            final gap = widget.externalGap;
            final visualTabCount = widget.tabs.length + (gap == null ? 0 : 1);
            final tabsWidth = widget.tabs.isEmpty
                ? 0.0
                : math.min(
                    tabWidth * visualTabCount + _listPadding,
                    maxTabsWidth,
                  );
            controller._lastRenderedTabsWidth = tabsWidth;
            final insertion = widget.insertionIndex;
            final scheme = Theme.of(context).colorScheme;
            final rtl = Directionality.of(context) == TextDirection.rtl;
            final gapPadding = gap == null ? 0.0 : tabWidth;

            return SizedBox(
              child: Stack(
                children: [
                  Row(
                    children: [
                      if (tabsWidth > 0)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxTabsWidth),
                          child: MouseRegion(
                            onEnter: (_) => controller._setHovered(true),
                            onExit: (_) => controller._setHovered(false),
                            child: AnimatedContainer(
                              duration: documentTabResizeDuration,
                              curve: Curves.linear,
                              width: tabsWidth,
                              child: ReorderableListView.builder(
                                key: const ValueKey('tab-strip'),
                                scrollController: controller.scrollController,
                                scrollDirection: Axis.horizontal,
                                buildDefaultDragHandles: false,
                                padding: EdgeInsets.only(
                                  left: rtl ? 4 + gapPadding : 4,
                                  right: rtl ? 4 : 4 + gapPadding,
                                ),
                                itemCount: widget.tabs.length,
                                onReorderItem: widget.onReorder,
                                itemBuilder: (context, index) => KeyedSubtree(
                                  key: ObjectKey(widget.tabs[index]),
                                  child: widget.tabBuilder(
                                    context,
                                    index,
                                    tabWidth,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      SizedBox(
                        width: _buttonWidth,
                        height: documentTabStripHeight,
                        child: IconButton(
                          key: const ValueKey('desktop-tab-add-button'),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: _buttonWidth,
                          ),
                          icon: const Icon(Icons.add),
                          tooltip: widget.labels.openTab,
                          onPressed: widget.onOpenTab,
                        ),
                      ),
                      const Spacer(key: ValueKey('desktop-tabs-spacer')),
                      SizedBox(
                        width: _buttonWidth,
                        height: documentTabStripHeight,
                        child: IconButton(
                          key: const ValueKey('desktop-tabs-button'),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: _buttonWidth,
                          ),
                          icon: const Icon(Icons.grid_view),
                          tooltip: widget.labels.viewAllTabs,
                          onPressed: widget.onViewAllTabs,
                        ),
                      ),
                    ],
                  ),
                  if (insertion != null)
                    PositionedDirectional(
                      start: 0,
                      width: tabsWidth > 0 ? tabsWidth : maxTabsWidth,
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          key: const ValueKey('tab-drag-drop-highlight'),
                          decoration: BoxDecoration(
                            color: scheme.primary.withAlpha(0x12),
                            border: Border.all(
                              color: scheme.primary.withAlpha(0xB0),
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  if (insertion != null && tabsWidth > 0)
                    PositionedDirectional(
                      start: (4 +
                              insertion * tabWidth -
                              (controller.scrollController.hasClients
                                  ? controller.scrollController.offset
                                  : 0.0))
                          .clamp(2.0, math.max(2.0, tabsWidth - 2))
                          .toDouble(),
                      top: 4,
                      bottom: 4,
                      child: IgnorePointer(
                        child: Container(
                          key: const ValueKey('tab-drag-insertion-indicator'),
                          width: 3,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(2),
                            boxShadow: [
                              BoxShadow(
                                color: scheme.shadow.withAlpha(0x50),
                                blurRadius: 3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      );

  double _tabWidth(double available) {
    if (widget.tabs.isEmpty) return 0;
    return (available / widget.tabs.length)
        .clamp(documentTabMinWidth, documentTabMaxWidth)
        .toDouble();
  }
}
