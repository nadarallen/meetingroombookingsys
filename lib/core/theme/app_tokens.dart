import 'package:flutter/material.dart';

/// Spacing scale shared by screens and components.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Status colours as background and foreground pairs, each at least 4.5:1.
@immutable
class AppStatusColors extends ThemeExtension<AppStatusColors> {
  const AppStatusColors({
    required this.good,
    required this.onGood,
    required this.waiting,
    required this.onWaiting,
  });

  static const light = AppStatusColors(
    good: Color(0xFFD7F0DC),
    onGood: Color(0xFF0B4A1E),
    waiting: Color(0xFFFFE2B3),
    onWaiting: Color(0xFF5C3A00),
  );

  static const dark = AppStatusColors(
    good: Color(0xFF14532D),
    onGood: Color(0xFFBDEBC8),
    waiting: Color(0xFF5A3D00),
    onWaiting: Color(0xFFFFDDAA),
  );

  final Color good;
  final Color onGood;
  final Color waiting;
  final Color onWaiting;

  @override
  AppStatusColors copyWith({
    Color? good,
    Color? onGood,
    Color? waiting,
    Color? onWaiting,
  }) {
    return AppStatusColors(
      good: good ?? this.good,
      onGood: onGood ?? this.onGood,
      waiting: waiting ?? this.waiting,
      onWaiting: onWaiting ?? this.onWaiting,
    );
  }

  @override
  AppStatusColors lerp(AppStatusColors? other, double t) {
    if (other == null) return this;
    return AppStatusColors(
      good: Color.lerp(good, other.good, t)!,
      onGood: Color.lerp(onGood, other.onGood, t)!,
      waiting: Color.lerp(waiting, other.waiting, t)!,
      onWaiting: Color.lerp(onWaiting, other.onWaiting, t)!,
    );
  }
}
