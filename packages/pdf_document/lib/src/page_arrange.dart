part of 'editor.dart';

/// Page-order patterns for rearranging a document's selected pages.
enum PdfPageArrangement {
  /// Reverses the selected pages.
  reverse,

  /// Interleaves the first and second halves of the selected pages.
  interleaveHalves,

  /// Interleaves the first half with the second half in reverse order.
  interleaveReversedHalves,

  /// Puts odd-numbered pages before even-numbered pages.
  separateOddEven;

  /// Returns a full document permutation. Only the slots in [pages] change;
  /// pages outside the selection keep their existing positions.
  List<int> order({
    required int pageCount,
    required Iterable<int> pages,
  }) {
    RangeError.checkNotNegative(pageCount, 'pageCount');
    final slots = pages.toList();
    if (slots.toSet().length != slots.length) {
      throw ArgumentError.value(
        slots,
        'pages',
        'page indices must be unique',
      );
    }
    for (final slot in slots) {
      RangeError.checkValidIndex(slot, null, 'pages', pageCount);
    }
    slots.sort();

    final selectedOrder = switch (this) {
      reverse => [for (var i = slots.length - 1; i >= 0; i--) i],
      interleaveHalves => _interleaveHalves(slots.length),
      interleaveReversedHalves =>
        _interleaveHalves(slots.length, reverseSecond: true),
      separateOddEven => [
          for (var i = 0; i < slots.length; i++)
            if (slots[i].isEven) i,
          for (var i = 0; i < slots.length; i++)
            if (slots[i].isOdd) i,
        ],
    };
    final order = List<int>.generate(pageCount, (index) => index);
    for (var i = 0; i < slots.length; i++) {
      order[slots[i]] = slots[selectedOrder[i]];
    }
    return order;
  }

  static List<int> _interleaveHalves(
    int count, {
    bool reverseSecond = false,
  }) {
    final firstCount = (count + 1) ~/ 2;
    final secondCount = count - firstCount;
    final order = <int>[];
    for (var i = 0; i < firstCount; i++) {
      order.add(i);
      if (i < secondCount) {
        order.add(reverseSecond ? count - 1 - i : firstCount + i);
      }
    }
    return order;
  }
}
