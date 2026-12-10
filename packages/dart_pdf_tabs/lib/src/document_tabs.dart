import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// The minimum contract required by [DocumentTabs].
abstract interface class DocumentTabEntry {
  String get title;

  /// Whether this tab is a placeholder that should move to the end when
  /// reopened. Hosts decide which loading or deferred states count.
  bool get isPlaceholder;

  void dispose();
}

/// Schedules work after the next frame, so removed tabs can be disposed only
/// after their widgets have unmounted.
typedef AfterFrame = void Function(VoidCallback callback);

void _postFrame(VoidCallback callback) =>
    SchedulerBinding.instance.addPostFrameCallback((_) => callback());

/// The open tabs in strip order, the active tab, and the restored prefix.
class DocumentTabs<T extends DocumentTabEntry> extends ChangeNotifier {
  DocumentTabs({AfterFrame? afterFrame})
      : _afterFrame = afterFrame ?? _postFrame;

  final AfterFrame _afterFrame;
  final List<T> _tabs = [];
  int _activeIndex = 0;
  int _restoredCount = 0;

  /// The tabs in strip order.
  List<T> get tabs => List.unmodifiable(_tabs);

  int get length => _tabs.length;
  bool get isEmpty => _tabs.isEmpty;
  bool get isNotEmpty => _tabs.isNotEmpty;
  T operator [](int index) => _tabs[index];
  int indexOf(T tab) => _tabs.indexOf(tab);
  bool contains(T tab) => _tabs.contains(tab);

  /// Index of the tab on screen; meaningless while [isEmpty].
  int get activeIndex => _activeIndex;

  /// The tab on screen, or null when none is open.
  T? get active =>
      _tabs.isEmpty ? null : _tabs[_activeIndex.clamp(0, _tabs.length - 1)];

  /// Number of restored tabs at the head of the strip.
  int get restoredCount => _restoredCount;

  /// Adds [tab] and makes it active, unless [activate] is false.
  ///
  /// Restored tabs join the restored prefix rather than the end, and take
  /// focus only while no explicitly opened tab is active.
  void add(T tab, {bool restored = false, bool activate = true}) {
    if (!restored) {
      _tabs.add(tab);
      if (activate || _tabs.length == 1) _activeIndex = _tabs.length - 1;
    } else {
      final at = _restoredCount.clamp(0, _tabs.length);
      final userTabActive = _tabs.isNotEmpty && _activeIndex >= at;
      _tabs.insert(at, tab);
      _restoredCount = at + 1;
      _activeIndex = userTabActive ? _activeIndex + 1 : at;
    }
    notifyListeners();
  }

  /// Inserts [tab] at [index] and makes it active.
  void insert(int index, T tab) {
    final at = index.clamp(0, _tabs.length);
    _tabs.insert(at, tab);
    if (at < _restoredCount) _restoredCount++;
    _activeIndex = at;
    notifyListeners();
  }

  /// Replaces [current] in place and disposes it after the unmounting frame.
  /// If [current] has already been removed, [replacement] is disposed instead.
  bool replace(T current, T replacement) {
    final index = _tabs.indexOf(current);
    if (index == -1) {
      replacement.dispose();
      return false;
    }
    _tabs[index] = replacement;
    notifyListeners();
    _afterFrame(current.dispose);
    return true;
  }

  /// Puts the tab at [index] on screen.
  void activate(int index) {
    if (index < 0 || index >= _tabs.length || index == _activeIndex) return;
    _activeIndex = index;
    notifyListeners();
  }

  /// Focuses [tab], moving an unopened restored placeholder to the end first.
  void focusOpened(T tab, {bool moveRestoredToEnd = false}) {
    final index = _tabs.indexOf(tab);
    if (index == -1) return;
    final move =
        index < _restoredCount && (moveRestoredToEnd || tab.isPlaceholder);
    if (move) {
      _restoredCount--;
      _tabs.add(_tabs.removeAt(index));
    }
    _activeIndex = move ? _tabs.length - 1 : index;
    notifyListeners();
  }

  /// Moves [oldIndex] to [newIndex], keeping the active tab selected.
  void reorder(int oldIndex, int newIndex) {
    final active = this.active;
    final moved = _tabs.removeAt(oldIndex);
    _tabs.insert(newIndex, moved);
    if (active != null) _activeIndex = _tabs.indexOf(active);
    notifyListeners();
  }

  /// Sorts by [compare], preserving the active tab and stable order for ties.
  void sort(int Function(T a, T b) compare) {
    if (_tabs.length < 2) return;
    final active = this.active;
    final order = {for (var i = 0; i < _tabs.length; i++) _tabs[i]: i};
    _tabs.sort((a, b) {
      final byKey = compare(a, b);
      return byKey != 0 ? byKey : order[a]!.compareTo(order[b]!);
    });
    if (active != null) _activeIndex = _tabs.indexOf(active);
    notifyListeners();
  }

  /// Sorts by title using [compareTabTitles].
  void sortByName() => sort((a, b) => compareTabTitles(a.title, b.title));

  /// Removes [targets], preserving the active tab when possible.
  void remove(Iterable<T> targets) {
    final active = this.active;
    final removed = <T>[];
    for (final tab in targets) {
      final index = _tabs.indexOf(tab);
      if (index == -1) continue;
      if (index < _restoredCount) _restoredCount--;
      _tabs.removeAt(index);
      removed.add(tab);
    }
    if (removed.isEmpty) return;
    final keep = active == null ? -1 : _tabs.indexOf(active);
    if (keep >= 0) {
      _activeIndex = keep;
    } else {
      if (_activeIndex >= _tabs.length) _activeIndex = _tabs.length - 1;
      if (_activeIndex < 0) _activeIndex = 0;
    }
    notifyListeners();
    _afterFrame(() {
      for (final tab in removed) {
        tab.dispose();
      }
    });
  }

  @override
  void dispose() {
    for (final tab in _tabs) {
      tab.dispose();
    }
    _tabs.clear();
    super.dispose();
  }
}

/// Orders titles case-insensitively with numeric digit runs and untitled tabs
/// last.
int compareTabTitles(String a, String b) {
  if (a.isEmpty || b.isEmpty) {
    return a.isEmpty == b.isEmpty ? 0 : (a.isEmpty ? 1 : -1);
  }
  final x = a.toLowerCase();
  final y = b.toLowerCase();
  var i = 0;
  var j = 0;
  while (i < x.length && j < y.length) {
    final cx = x.codeUnitAt(i);
    final cy = y.codeUnitAt(j);
    if (_isDigit(cx) && _isDigit(cy)) {
      final si = i;
      final sj = j;
      while (i < x.length && _isDigit(x.codeUnitAt(i))) {
        i++;
      }
      while (j < y.length && _isDigit(y.codeUnitAt(j))) {
        j++;
      }
      final nx = x.substring(si, i).replaceFirst(RegExp('^0+'), '');
      final ny = y.substring(sj, j).replaceFirst(RegExp('^0+'), '');
      if (nx.length != ny.length) return nx.length.compareTo(ny.length);
      final byDigits = nx.compareTo(ny);
      if (byDigits != 0) return byDigits;
      continue;
    }
    if (cx != cy) return cx.compareTo(cy);
    i++;
    j++;
  }
  final byRest = (x.length - i).compareTo(y.length - j);
  return byRest != 0 ? byRest : a.compareTo(b);
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
