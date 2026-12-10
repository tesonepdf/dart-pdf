import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'document_tabs.dart';
import 'document_tabs_labels.dart';

typedef DocumentTabTileSelection = ({
  bool selecting,
  bool checked,
  VoidCallback toggle,
});

/// Searchable, multi-select grid for a host's open tabs.
class DocumentTabsOverview<T extends DocumentTabEntry> extends StatefulWidget {
  const DocumentTabsOverview({
    super.key,
    required this.tabs,
    required this.activeIndex,
    required this.keyPrefix,
    required this.headerTopPadding,
    required this.autofocusSearch,
    required this.labels,
    required this.onOpen,
    required this.onActivate,
    required this.shareLabel,
    required this.shareIcon,
    required this.onShare,
    required this.onCloseTabs,
    required this.tileBuilder,
  });

  final List<T> tabs;
  final int activeIndex;
  final String keyPrefix;
  final double headerTopPadding;
  final bool autofocusSearch;
  final DocumentTabsLabels labels;
  final VoidCallback onOpen;
  final ValueChanged<int> onActivate;
  final String shareLabel;
  final IconData shareIcon;
  final Future<void> Function(List<T> tabs) onShare;
  final Future<void> Function(List<T> tabs) onCloseTabs;
  final Widget Function(
    BuildContext context,
    int index,
    DocumentTabTileSelection selection,
  ) tileBuilder;

  static const double _padding = 12;
  static const gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 220,
    mainAxisSpacing: _padding,
    crossAxisSpacing: _padding,
    childAspectRatio: 0.78,
  );

  @override
  State<DocumentTabsOverview<T>> createState() =>
      _DocumentTabsOverviewState<T>();
}

class _DocumentTabsOverviewState<T extends DocumentTabEntry>
    extends State<DocumentTabsOverview<T>> {
  final _query = TextEditingController();
  ScrollController? _scroll;
  Set<T>? _selected;

  void _toggle(T tab) => setState(() {
        final selected = _selected ??= {};
        if (!selected.remove(tab)) selected.add(tab);
      });

  void _toggleAll(List<int> matches) => setState(() {
        final selected = _selected ??= {};
        final shown = [for (final i in matches) widget.tabs[i]];
        if (shown.every(selected.contains)) {
          selected.removeAll(shown);
        } else {
          selected.addAll(shown);
        }
      });

  List<T> get _checkedTabs => [
        for (final tab in widget.tabs)
          if (_selected!.contains(tab)) tab
      ];

  @override
  void dispose() {
    _query.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  List<int> _matches() {
    final query = _query.text.trim().toLowerCase();
    final tabs = widget.tabs;
    return [
      for (var i = 0; i < tabs.length; i++)
        if (query.isEmpty || tabs[i].title.toLowerCase().contains(query)) i,
    ];
  }

  double _activeOffset(Size size, int count) {
    final active = widget.activeIndex;
    if (active <= 0 || active >= count) return 0;
    const padding = DocumentTabsOverview._padding;
    final layout = DocumentTabsOverview.gridDelegate.getLayout(
      SliverConstraints(
        axisDirection: AxisDirection.down,
        growthDirection: GrowthDirection.forward,
        userScrollDirection: ScrollDirection.idle,
        scrollOffset: 0,
        precedingScrollExtent: 0,
        overlap: 0,
        remainingPaintExtent: size.height,
        crossAxisExtent: math.max(0, size.width - 2 * padding),
        crossAxisDirection: AxisDirection.right,
        viewportMainAxisExtent: size.height,
        remainingCacheExtent: size.height,
        cacheOrigin: 0,
      ),
    ) as SliverGridRegularTileLayout;
    final stride = layout.mainAxisStride;
    final rows = (count + layout.crossAxisCount - 1) ~/ layout.crossAxisCount;
    final row = active ~/ layout.crossAxisCount;
    final contentHeight = 2 * padding + rows * stride - padding;
    final maxOffset = math.max(0.0, contentHeight - size.height);
    final centred = padding +
        row * stride +
        layout.childMainAxisExtent / 2 -
        size.height / 2;
    return centred.clamp(0.0, maxOffset);
  }

  Widget _buildSelectionHeader(
    BuildContext context,
    Set<T> selected,
    List<int> matches,
  ) {
    final material = MaterialLocalizations.of(context);
    final prefix = widget.keyPrefix;
    final none = selected.isEmpty;
    return Row(
      children: [
        IconButton(
          key: ValueKey('$prefix-tabs-select-done'),
          icon: const Icon(Icons.arrow_back),
          tooltip: material.cancelButtonLabel,
          onPressed: () => setState(() => _selected = null),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            material.selectedRowCountTitle(selected.length),
            key: ValueKey('$prefix-tabs-selected-count'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton(
          key: ValueKey('$prefix-tabs-select-all'),
          icon: const Icon(Icons.select_all),
          tooltip: material.selectAllButtonLabel,
          onPressed: matches.isEmpty ? null : () => _toggleAll(matches),
        ),
        IconButton(
          key: ValueKey('$prefix-tabs-share-selected'),
          icon: Icon(widget.shareIcon),
          tooltip: widget.shareLabel,
          onPressed: none ? null : () => widget.onShare(_checkedTabs),
        ),
        IconButton(
          key: ValueKey('$prefix-tabs-close-selected'),
          icon: const Icon(Icons.close),
          tooltip: widget.labels.closeSelectedTabs,
          onPressed: none
              ? null
              : () async {
                  await widget.onCloseTabs(_checkedTabs);
                  if (mounted) setState(() {});
                },
        ),
      ],
    );
  }

  void _onQueryChanged(String _) {
    setState(() {});
    final scroll = _scroll;
    if (scroll != null && scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final prefix = widget.keyPrefix;
    final labels = widget.labels;
    final matches = _matches();
    _selected?.removeWhere((tab) => !widget.tabs.contains(tab));
    final selected = _selected;
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
              selected == null ? 20 : 8, widget.headerTopPadding, 12, 8),
          child: selected == null
              ? Row(
                  children: [
                    Expanded(
                      child:
                          Text(labels.tabs, style: theme.textTheme.titleMedium),
                    ),
                    IconButton(
                      key: ValueKey('$prefix-tabs-select'),
                      icon: const Icon(Icons.checklist),
                      tooltip: labels.selectTabs,
                      onPressed: () => setState(() => _selected = {}),
                    ),
                    IconButton(
                      key: ValueKey('$prefix-tabs-open'),
                      icon: const Icon(Icons.add),
                      tooltip: labels.openTab,
                      onPressed: widget.onOpen,
                    ),
                  ],
                )
              : _buildSelectionHeader(context, selected, matches),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: TextField(
            key: ValueKey('$prefix-tabs-search'),
            controller: _query,
            autofocus: widget.autofocusSearch,
            textInputAction: TextInputAction.go,
            decoration: InputDecoration(
              hintText: labels.searchTabs,
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      key: ValueKey('$prefix-tabs-search-clear'),
                      icon: const Icon(Icons.clear),
                      tooltip: labels.clearTabSearch,
                      onPressed: () {
                        _query.clear();
                        _onQueryChanged('');
                      },
                    ),
              isDense: true,
              border: const OutlineInputBorder(),
            ),
            onChanged: _onQueryChanged,
            onSubmitted: (_) {
              if (matches.isEmpty) return;
              if (selected != null) {
                _toggle(widget.tabs[matches.first]);
              } else {
                widget.onActivate(matches.first);
              }
            },
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  _scroll ??= ScrollController(
                    initialScrollOffset:
                        _activeOffset(constraints.biggest, widget.tabs.length),
                  );
                  return GridView.builder(
                    key: ValueKey('$prefix-tabs-grid'),
                    controller: _scroll,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                    padding:
                        const EdgeInsets.all(DocumentTabsOverview._padding),
                    gridDelegate: DocumentTabsOverview.gridDelegate,
                    itemCount: matches.length,
                    itemBuilder: (context, i) {
                      final index = matches[i];
                      final tab = widget.tabs[index];
                      return widget.tileBuilder(context, index, (
                        selecting: selected != null,
                        checked: selected?.contains(tab) ?? false,
                        toggle: () => _toggle(tab),
                      ));
                    },
                  );
                },
              ),
              if (matches.isEmpty)
                Center(
                  key: ValueKey('$prefix-tabs-no-matches'),
                  child: Text(
                    labels.noMatchingTabs,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            labels.openCount(widget.tabs.length),
            style: theme.textTheme.labelMedium
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
