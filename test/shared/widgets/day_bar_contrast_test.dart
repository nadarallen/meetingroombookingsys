import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/theme/app_theme.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  test('DayBar free outline meets WCAG 1.4.11 3:1 contrast in light and dark',
      () {
    final lightScheme = AppTheme.light.colorScheme;
    final darkScheme = AppTheme.dark.colorScheme;

    expect(
      _contrastRatio(lightScheme.outline, lightScheme.surface),
      greaterThanOrEqualTo(3.0),
    );
    expect(
      _contrastRatio(darkScheme.outline, darkScheme.surface),
      greaterThanOrEqualTo(3.0),
    );
  });
}
