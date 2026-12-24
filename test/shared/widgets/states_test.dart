import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/theme/app_theme.dart';
import 'package:meeting_room_booking/core/theme/app_tokens.dart';
import 'package:meeting_room_booking/shared/widgets/app_error.dart';
import 'package:meeting_room_booking/shared/widgets/status_badge.dart';

import '../../helpers/screen.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05;
  final y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    test('$name status colours are at least 4.5:1', () {
      final colors = theme.extension<AppStatusColors>()!;
      expect(_contrast(colors.good, colors.onGood), greaterThanOrEqualTo(4.5));
      expect(_contrast(colors.waiting, colors.onWaiting),
          greaterThanOrEqualTo(4.5));
      expect(
        _contrast(theme.colorScheme.errorContainer,
            theme.colorScheme.onErrorContainer),
        greaterThanOrEqualTo(4.5),
      );
    });

    testWidgets('$name error state and badges meet the guidelines at 200%',
        (tester) async {
      useSmallPhone(tester, textScale: 2);
      var retries = 0;
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Column(
            children: [
              const StatusBadge(
                icon: Icons.check_circle,
                label: 'Confirmed',
                tone: StatusTone.good,
              ),
              Expanded(
                child: AppError(
                  message: 'Unable to load rooms. Please try again later.',
                  onRetry: () => retries++,
                ),
              ),
            ],
          ),
        ),
      ));

      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      expect(retries, 1);
    });
  }
}
