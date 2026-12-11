import 'package:dart_pdf_tabs/dart_pdf_tabs.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Tab implements DocumentTabEntry {
  _Tab(this.title, {this.isPlaceholder = false});

  @override
  final String title;

  @override
  final bool isPlaceholder;

  bool disposed = false;

  @override
  void dispose() => disposed = true;
}

DocumentTabsLabels _labels() => DocumentTabsLabels(
      tabs: 'Tabs',
      untitled: 'Untitled',
      closeTab: 'Close tab',
      openTab: 'Open PDF',
      viewAllTabs: 'View all tabs',
      selectTabs: 'Select tabs',
      closeSelectedTabs: 'Close selected tabs',
      searchTabs: 'Search tabs',
      clearTabSearch: 'Clear search',
      noMatchingTabs: 'No matching tabs',
      openCount: (count) => '$count tabs open',
    );

void main() {
  test('generic tab set moves reopened placeholders after the restored block',
      () {
    final deferred = _Tab('deferred', isPlaceholder: true);
    final otherRestored = _Tab('other');
    final launched = _Tab('launched');
    final tabs = DocumentTabs<_Tab>()
      ..add(deferred, restored: true)
      ..add(otherRestored, restored: true)
      ..add(launched);

    tabs.focusOpened(deferred);

    expect(tabs.tabs, [otherRestored, launched, deferred]);
    expect(tabs.active, same(deferred));
    expect(tabs.restoredCount, 1);
    tabs.dispose();
  });

  test('remove disposes only after the supplied frame callback', () {
    VoidCallback? afterFrame;
    final removed = _Tab('removed');
    final remaining = _Tab('remaining');
    final tabs = DocumentTabs<_Tab>(afterFrame: (callback) {
      afterFrame = callback;
    })
      ..add(removed)
      ..add(remaining);

    tabs.remove([removed]);

    expect(tabs.tabs, [remaining]);
    expect(removed.disposed, isFalse);
    afterFrame!();
    expect(removed.disposed, isTrue);
    tabs.dispose();
  });

  testWidgets('strip delegates tab content and exposes host labels',
      (tester) async {
    var opened = 0;
    final controller = DocumentTabStripController();
    addTearDown(controller.dispose);
    final tabs = [_Tab('one'), _Tab('two')];

    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 700,
        height: documentTabStripHeight,
        child: DocumentTabStrip<_Tab>(
          tabs: tabs,
          controller: controller,
          labels: _labels(),
          tabBuilder: (context, index, width) => SizedBox(
            width: width,
            child: Text(tabs[index].title),
          ),
          onReorder: (_, __) {},
          onOpenTab: () => opened++,
          onViewAllTabs: () {},
        ),
      ),
    ));

    expect(find.text('one'), findsOneWidget);
    expect(find.text('two'), findsOneWidget);
    expect(find.byKey(const ValueKey('tab-strip')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('desktop-tab-add-button')));
    expect(opened, 1);
  });

  testWidgets('overview filters tabs and asks the host to build each tile',
      (tester) async {
    final tabs = [_Tab('one'), _Tab('two')];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 700,
          height: 500,
          child: DocumentTabsOverview<_Tab>(
            tabs: tabs,
            activeIndex: 1,
            keyPrefix: 'test',
            headerTopPadding: 0,
            autofocusSearch: false,
            labels: _labels(),
            onOpen: () {},
            onActivate: (_) {},
            shareLabel: 'Share',
            shareIcon: Icons.share,
            onShare: (_) async {},
            onCloseTabs: (_) async {},
            tileBuilder: (context, index, selection) => Text(tabs[index].title),
          ),
        ),
      ),
    ));

    expect(find.text('one'), findsOneWidget);
    expect(find.text('two'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('test-tabs-search')),
      'missing',
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('test-tabs-no-matches')), findsOneWidget);
    expect(find.text('No matching tabs'), findsOneWidget);
  });

  testWidgets('tile delegates the multi-select action', (tester) async {
    var toggled = false;
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 220,
        height: 240,
        child: DocumentTabTile(
          title: 'drawing.pdf',
          active: false,
          dirty: true,
          preview: const ColoredBox(color: Colors.white),
          labels: _labels(),
          selection: (
            selecting: true,
            checked: false,
            toggle: () => toggled = true,
          ),
          onTap: () {},
          onClose: () {},
        ),
      ),
    ));

    expect(find.byKey(const ValueKey('mobile-tab-tile')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('mobile-tab-tile-checkbox')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-tab-tile-checkbox')));
    expect(toggled, isTrue);
  });
}
