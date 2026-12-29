import 'package:flutter/material.dart';

import '../../core/utils/formatters.dart';

/// Formats [dt] as a time string with a non-breaking space before AM/PM
/// so times never wrap across lines.
String formatTimeNbsp(BuildContext context, DateTime dt) {
  return formatTime(context, dt).replaceAll(' ', '\u00A0');
}
