import 'package:flutter/widgets.dart';

/// User-facing strings supplied by a host so tab widgets stay localization
/// agnostic.
class DocumentTabsLabels {
  const DocumentTabsLabels({
    required this.tabs,
    required this.untitled,
    required this.closeTab,
    required this.openTab,
    required this.viewAllTabs,
    required this.selectTabs,
    required this.closeSelectedTabs,
    required this.searchTabs,
    required this.clearTabSearch,
    required this.noMatchingTabs,
    required this.openCount,
  });

  final String tabs;
  final String untitled;
  final String closeTab;
  final String openTab;
  final String viewAllTabs;
  final String selectTabs;
  final String closeSelectedTabs;
  final String searchTabs;
  final String clearTabSearch;
  final String noMatchingTabs;
  final String Function(int count) openCount;
}
