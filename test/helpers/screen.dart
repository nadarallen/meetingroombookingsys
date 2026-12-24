import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

/// A narrow phone, optionally with 200% text. Resets after the test.
void useSmallPhone(
  WidgetTester tester, {
  double textScale = 1,
  double height = 800,
}) {
  tester.view.physicalSize = Size(360, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}
