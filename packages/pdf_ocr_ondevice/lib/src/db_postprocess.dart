import 'dart:typed_data';

import 'package:flutter/painting.dart';

/// A text region found by detection, as an axis-aligned box in the original
/// image's pixel space (top-left origin, y down) with the mean detector
/// probability over its pixels.
class DetectedBox {
  const DetectedBox({required this.rect, required this.score});

  final Rect rect;
  final double score;
}

/// Extracts text boxes from a DB-style detection probability map.
///
/// [probMap] is a row-major `width` x `height` map of values in `[0, 1]`
/// (the detector's per-pixel text probability). The map is binarized at
/// [threshold]; each 4-connected blob becomes one axis-aligned box, dropped
/// if its mean probability is below [boxScoreThreshold] or it is smaller than
/// [minSize] on either side. Boxes are then unclipped and finally scaled by
/// [scaleX]/[scaleY] back into the original image's pixels.
///
/// **Unclip** is DB's own (and PaddleOCR's `DBPostProcess.unclip`): DB trains
/// on text polygons shrunk inwards by `area * (1 - r^2) / perimeter`, so a
/// detection is grown back *outwards by a distance* `area * unclipRatio /
/// perimeter` on every side - not scaled about its centre. For a line of
/// text that is wide and short, the distance is set by the height, so the
/// box gains vertical margin for ascenders/descenders while its ends grow by
/// the same few pixels instead of reaching into the neighbouring label.
///
/// A blob much taller than a typical line (two lines that touch) is cut
/// again between its lines, and the boxes come back in reading order
/// (see [_readingOrder]).
///
/// This uses axis-aligned bounding boxes rather than rotated min-area rects:
/// the OCR layer this feeds (`PdfEditor.injectTextLayer`) places runs along
/// the page's on-screen reading direction (horizontal in this raster), and
/// axis-aligned boxes keep the post-process pure-Dart and robust.
List<DetectedBox> extractDetectionBoxes(
  Float32List probMap,
  int width,
  int height, {
  double threshold = 0.3,
  double boxScoreThreshold = 0.6,
  double unclipRatio = 1.5,
  int minSize = 3,
  double scaleX = 1.0,
  double scaleY = 1.0,
}) {
  final visited = Uint8List(width * height);
  final components = <_Component>[];
  final stack = <int>[];
  final members = <int>[];

  for (var start = 0; start < probMap.length; start++) {
    if (visited[start] != 0 || probMap[start] < threshold) continue;
    // Flood-fill this connected component.
    var minX = width, minY = height, maxX = -1, maxY = -1;
    var sum = 0.0;
    members.clear();
    stack.add(start);
    visited[start] = 1;
    while (stack.isNotEmpty) {
      final idx = stack.removeLast();
      final x = idx % width;
      final y = idx ~/ width;
      sum += probMap[idx];
      members.add(idx);
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
      // 4-neighbours.
      if (x > 0) _push(stack, visited, probMap, idx - 1, threshold);
      if (x < width - 1) _push(stack, visited, probMap, idx + 1, threshold);
      if (y > 0) _push(stack, visited, probMap, idx - width, threshold);
      if (y < height - 1) {
        _push(stack, visited, probMap, idx + width, threshold);
      }
    }

    final boxW = maxX - minX + 1;
    final boxH = maxY - minY + 1;
    if (boxW < minSize || boxH < minSize) continue;
    final score = sum / members.length;
    if (score < boxScoreThreshold) continue;

    // Per-row profile of the blob: lets a blob that swallowed two touching
    // lines be cut again between them (see [_splitRows]).
    final rowMin = Int32List(boxH)..fillRange(0, boxH, width);
    final rowMax = Int32List(boxH)..fillRange(0, boxH, -1);
    final rowCount = Int32List(boxH);
    final rowSum = Float64List(boxH);
    for (final idx in members) {
      final x = idx % width;
      final y = idx ~/ width - minY;
      if (x < rowMin[y]) rowMin[y] = x;
      if (x > rowMax[y]) rowMax[y] = x;
      rowCount[y]++;
      rowSum[y] += probMap[idx];
    }
    components.add(_Component(
        minY: minY,
        rowMin: rowMin,
        rowMax: rowMax,
        rowCount: rowCount,
        rowSum: rowSum));
  }

  // A typical single-line height, to recognize blobs that are several lines.
  double medianHeight = 0;
  if (components.isNotEmpty) {
    final heights = [for (final c in components) c.height]..sort();
    medianHeight = heights[heights.length ~/ 2].toDouble();
  }

  final boxes = <DetectedBox>[];
  for (final c in components) {
    for (final (from, to) in _splitRows(c, medianHeight)) {
      // Bounds and score of this part, from the rows that really have text.
      var minX = width, maxX = -1, top = -1, bottom = -1;
      var sum = 0.0;
      var count = 0;
      for (var y = from; y <= to; y++) {
        if (c.rowCount[y] == 0) continue;
        if (top < 0) top = y;
        bottom = y;
        if (c.rowMin[y] < minX) minX = c.rowMin[y];
        if (c.rowMax[y] > maxX) maxX = c.rowMax[y];
        sum += c.rowSum[y];
        count += c.rowCount[y];
      }
      if (count == 0) continue;
      final boxW = maxX - minX + 1;
      final boxH = bottom - top + 1;
      if (boxW < minSize || boxH < minSize) continue;
      final minY = c.minY + top;
      final maxY = c.minY + bottom;

      // Unclip: offset every side outwards by area * ratio / perimeter.
      final d = boxW * boxH * unclipRatio / (2 * (boxW + boxH));
      final rect = Rect.fromLTRB(
        ((minX - d) * scaleX).clamp(0.0, width * scaleX),
        ((minY - d) * scaleY).clamp(0.0, height * scaleY),
        ((maxX + 1 + d) * scaleX).clamp(0.0, width * scaleX),
        ((maxY + 1 + d) * scaleY).clamp(0.0, height * scaleY),
      );
      boxes.add(DetectedBox(rect: rect, score: sum / count));
    }
  }

  return _readingOrder(boxes);
}

/// One detected blob with its per-row profile (rows counted from [minY]).
class _Component {
  _Component({
    required this.minY,
    required this.rowMin,
    required this.rowMax,
    required this.rowCount,
    required this.rowSum,
  });

  final int minY;
  final Int32List rowMin;
  final Int32List rowMax;
  final Int32List rowCount;
  final Float64List rowSum;

  int get height => rowCount.length;
}

/// A blob taller than this many typical line heights may be several lines.
const double _splitHeightFactor = 1.9;

/// A row counts as the gap between two lines when it holds at most this
/// share of the blob's densest row.
const double _valleyRatio = 0.2;

/// Cuts a blob that swallowed touching lines at the emptiest row between them
/// (looked for only in the middle half, so ascenders and descenders of one
/// line are never cut off), and keeps cutting each piece while it is still
/// much taller than a line. Returns inclusive row ranges.
List<(int, int)> _splitRows(_Component c, double medianHeight) {
  final out = <(int, int)>[];
  void split(int from, int to) {
    final h = to - from + 1;
    if (medianHeight > 0 && h > medianHeight * _splitHeightFactor) {
      var maxCount = 0;
      for (var y = from; y <= to; y++) {
        if (c.rowCount[y] > maxCount) maxCount = c.rowCount[y];
      }
      final lo = from + (h * 0.25).floor();
      final hi = to - (h * 0.25).floor();
      var best = -1;
      var bestCount = maxCount + 1;
      for (var y = lo; y <= hi; y++) {
        if (c.rowCount[y] < bestCount) {
          bestCount = c.rowCount[y];
          best = y;
        }
      }
      if (best > from && best < to && bestCount <= maxCount * _valleyRatio) {
        split(from, best - 1);
        split(best + 1, to);
        return;
      }
    }
    out.add((from, to));
  }

  split(0, c.height - 1);
  return out;
}

/// Reading order: lines top to bottom, and inside a line (boxes whose
/// vertical centres fall within half a line height of each other) left to
/// right - so words a pixel higher or lower than their neighbour are not
/// read out of turn.
List<DetectedBox> _readingOrder(List<DetectedBox> boxes) {
  final sorted = [...boxes]
    ..sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));
  final rows = <List<DetectedBox>>[];
  var rowCy = 0.0, rowH = 0.0;
  for (final b in sorted) {
    final cy = b.rect.center.dy;
    final h = b.rect.height;
    if (rows.isNotEmpty && (cy - rowCy).abs() <= 0.5 * (h < rowH ? h : rowH)) {
      final row = rows.last..add(b);
      rowCy += (cy - rowCy) / row.length;
      rowH += (h - rowH) / row.length;
    } else {
      rows.add([b]);
      rowCy = cy;
      rowH = h;
    }
  }
  return [
    for (final row in rows)
      ...(row..sort((a, b) => a.rect.left.compareTo(b.rect.left))),
  ];
}

void _push(List<int> stack, Uint8List visited, Float32List map, int idx,
    double threshold) {
  if (visited[idx] == 0 && map[idx] >= threshold) {
    visited[idx] = 1;
    stack.add(idx);
  }
}
