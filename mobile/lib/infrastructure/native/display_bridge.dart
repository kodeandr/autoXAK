/// Physical display geometry, read-only.
///
/// The HUD perimeter has to follow the actual glass: a phone with rounded
/// display corners clips a square border into four ugly triangles. Android 12+
/// reports the real per-corner radii through `RoundedCorner`; everything else
/// falls back to what the Flutter view can tell us.
library;

import 'dart:ui' show Radius;

import 'package:flutter/painting.dart' show EdgeInsets;
import 'package:flutter/services.dart';

/// The radius used when the platform cannot report the glass but the screen is
/// clearly not a plain rectangle (a cutout, a status bar carved into the panel).
///
/// It is only ever a *border* radius on the HUD: erring towards a curve can
/// never clip the stroke, while erring towards a square corner does — and that
/// is the exact bug this file exists to prevent.
const double kFallbackRoundedCornerRadius = 28.0;

/// Decides which radii the HUD perimeter should follow.
///
/// 1. Real hardware radii whenever the platform reports any — the perimeter
///    then traces the actual glass.
/// 2. Otherwise, a sane rounded radius on a screen with system insets (the
///    display has *some* shape to respect, we just cannot measure it).
/// 3. `0` — a true square — only on a display that reports neither a curve nor
///    any inset.
ScreenCornerRadii resolveScreenCornerRadii({
  required ScreenCornerRadii hardware,
  required EdgeInsets viewPadding,
}) {
  if (hardware.isRounded) return hardware;
  final hasInsets =
      viewPadding.top > 0 ||
      viewPadding.right > 0 ||
      viewPadding.bottom > 0 ||
      viewPadding.left > 0;
  if (!hasInsets) return ScreenCornerRadii.zero;
  return const ScreenCornerRadii(
    topLeft: kFallbackRoundedCornerRadius,
    topRight: kFallbackRoundedCornerRadius,
    bottomLeft: kFallbackRoundedCornerRadius,
    bottomRight: kFallbackRoundedCornerRadius,
  );
}

/// The screen's four corner radii in logical pixels, as the display reports
/// them. All-zero means the panel is rectangular.
class ScreenCornerRadii {
  final double topLeft;
  final double topRight;
  final double bottomLeft;
  final double bottomRight;

  const ScreenCornerRadii({
    this.topLeft = 0,
    this.topRight = 0,
    this.bottomLeft = 0,
    this.bottomRight = 0,
  });

  static const ScreenCornerRadii zero = ScreenCornerRadii();

  bool get isRounded =>
      topLeft > 0 || topRight > 0 || bottomLeft > 0 || bottomRight > 0;

  Radius get topLeftRadius => Radius.circular(topLeft);
  Radius get topRightRadius => Radius.circular(topRight);
  Radius get bottomLeftRadius => Radius.circular(bottomLeft);
  Radius get bottomRightRadius => Radius.circular(bottomRight);

  ScreenCornerRadii copyWith({
    double? topLeft,
    double? topRight,
    double? bottomLeft,
    double? bottomRight,
  }) => ScreenCornerRadii(
    topLeft: topLeft ?? this.topLeft,
    topRight: topRight ?? this.topRight,
    bottomLeft: bottomLeft ?? this.bottomLeft,
    bottomRight: bottomRight ?? this.bottomRight,
  );

  @override
  bool operator ==(Object other) =>
      other is ScreenCornerRadii &&
      other.topLeft == topLeft &&
      other.topRight == topRight &&
      other.bottomLeft == bottomLeft &&
      other.bottomRight == bottomRight;

  @override
  int get hashCode => Object.hash(topLeft, topRight, bottomLeft, bottomRight);

  /// Reads a `{topLeft, topRight, bottomLeft, bottomRight}` map, tolerating
  /// ints, missing keys and negative values (which are not radii).
  factory ScreenCornerRadii.fromMap(Object? raw) {
    if (raw is! Map) return zero;
    double corner(String key) {
      final value = raw[key];
      if (value is! num) return 0;
      final asDouble = value.toDouble();
      return asDouble.isFinite && asDouble > 0 ? asDouble : 0;
    }

    return ScreenCornerRadii(
      topLeft: corner('topLeft'),
      topRight: corner('topRight'),
      bottomLeft: corner('bottomLeft'),
      bottomRight: corner('bottomRight'),
    );
  }

  @override
  String toString() =>
      'ScreenCornerRadii($topLeft, $topRight, $bottomLeft, $bottomRight)';
}

/// `com.autoxak.mobile/display` — read-only queries about the physical screen.
class DisplayBridge {
  static const methodChannel = MethodChannel('com.autoxak.mobile/display');

  /// The hardware corner radii, or [ScreenCornerRadii.zero] when the platform
  /// cannot answer (API < 31, a rectangular panel, a missing plugin in tests).
  ///
  /// Never throws: an unavailable channel must not take the HUD down, it just
  /// means the perimeter uses the view-based fallback instead.
  static Future<ScreenCornerRadii> getScreenCornerRadii() async {
    try {
      final raw = await methodChannel.invokeMethod<Object?>(
        'getScreenCornerRadii',
      );
      return ScreenCornerRadii.fromMap(raw);
    } catch (_) {
      return ScreenCornerRadii.zero;
    }
  }
}
