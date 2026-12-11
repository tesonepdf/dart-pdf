import 'package:flutter/painting.dart';

/// Display-only linear inversion used for PDF page dark mode.
class PdfDarkModeToneCurve {
  /// Creates a curve at the requested inversion strength.
  const PdfDarkModeToneCurve({required this.strength});

  /// Lowest supported curve strength.
  static const minStrength = 0.65;

  /// Highest supported curve strength.
  static const maxStrength = 1.0;

  /// Default curve strength.
  static const defaultStrength = 0.84;

  /// Inversion strength, clamped to [minStrength]–[maxStrength].
  final double strength;

  /// Maps normalized luminance through the curve.
  double map(double luminance) {
    final amount = strength.clamp(minStrength, maxStrength).toDouble();
    final input = luminance.clamp(0.0, 1.0).toDouble();
    return input * (1 - 2 * amount) + amount;
  }

  /// Matrix filter applying the same curve to the RGB channels.
  ColorFilter get colorFilter {
    final amount = strength.clamp(minStrength, maxStrength).toDouble();
    final scale = 1 - 2 * amount;
    final offset = 255 * amount;
    return ColorFilter.matrix([
      scale,
      0,
      0,
      0,
      offset,
      0,
      scale,
      0,
      0,
      offset,
      0,
      0,
      scale,
      0,
      offset,
      0,
      0,
      0,
      1,
      0,
    ]);
  }
}
