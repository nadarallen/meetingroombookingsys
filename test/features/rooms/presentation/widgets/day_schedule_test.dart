import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/rooms/presentation/widgets/day_schedule.dart';

import '../../../../helpers/test_helpers.dart';

void main() {
  final settings = AppSettings(
    businessStartHour: 8,
    businessEndHour: 18,
  );
  final now = siteTime(2026, 12, 27, 10, 5);
  final today = DateTime.utc(2026, 12, 27);

  group('buildDayScheduleSlots', () {
    test('splits past time at next quarter hour and keeps own booking title',
        () {
      final bookings = [
        Booking(
          id: 'b1',
          roomId: 'r1',
          userId: 'u1',
          title: 'Sprint Sync',
          startTime: siteTime(2026, 12, 27, 11, 0),
          endTime: siteTime(2026, 12, 27, 12, 0),
          status: BookingStatus.confirmed,
        ),
        Booking(
          id: 'b2',
          roomId: 'r1',
          userId: 'u2',
          title: 'Secret Meeting',
          startTime: siteTime(2026, 12, 27, 14, 0),
          endTime: siteTime(2026, 12, 27, 15, 0),
          status: BookingStatus.confirmed,
        ),
      ];

      final slots = buildDayScheduleSlots(
        day: today,
        bookings: bookings,
        settings: settings,
        now: now,
        currentUserId: 'u1',
      );

      // 8:00-10:15 past, 10:15-11:00 free, 11:00-12:00 own, 12:00-14:00 free,
      // 14:00-15:00 other booked, 15:00-18:00 free
      expect(slots.length, 6);
      expect(slots[0].isPast, isTrue);
      expect(slots[0].end.toUtc(), siteTime(2026, 12, 27, 10, 15));

      expect(slots[1].isBooked, isFalse);
      expect(slots[1].isPast, isFalse);
      expect(slots[1].start.toUtc(), siteTime(2026, 12, 27, 10, 15));

      expect(slots[2].isBooked, isTrue);
      expect(slots[2].isOwn, isTrue);
      expect(slots[2].title, 'Sprint Sync');

      expect(slots[4].isBooked, isTrue);
      expect(slots[4].isOwn, isFalse);
      expect(slots[4].title, isNull);
    });
  });

  group('DaySchedule widget', () {
    testWidgets('tapping a free stretch passes day and start to onBookSlot',
        (tester) async {
      DateTime? tappedDay;
      DateTime? tappedStart;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DaySchedule(
                selectedDay: today,
                onSelectDay: (_) {},
                bookings: const [],
                settings: settings,
                now: now,
                onBookSlot: (day, start) {
                  tappedDay = day;
                  tappedStart = start;
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('Today'), findsOneWidget);
      final freeButton = find.textContaining('Free,');
      expect(freeButton, findsOneWidget);
      await tester.tap(freeButton);
      expect(tappedDay, today);
      expect(tappedStart?.toUtc(), siteTime(2026, 12, 27, 10, 15));
    });

    testWidgets('shows Connect to see this day when offline and unsynced',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DaySchedule(
              selectedDay: today.add(const Duration(days: 10)),
              onSelectDay: (_) {},
              bookings: const [],
              settings: settings,
              now: now,
              hasSyncedOnce: false,
              onBookSlot: (_, __) {},
            ),
          ),
        ),
      );

      expect(find.text('Connect to see this day'), findsOneWidget);
    });

    testWidgets('splits today at UTC quarter-hour boundary when now is UTC',
        (tester) async {
      final utcNow = DateTime.utc(2026, 12, 27, 4, 40);
      final siteToday = DateTime.utc(2026, 12, 27);
      DateTime? tappedStart;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DaySchedule(
                selectedDay: siteToday,
                onSelectDay: (_) {},
                bookings: const [],
                settings: settings,
                now: utcNow,
                onBookSlot: (_, start) => tappedStart = start,
              ),
            ),
          ),
        ),
      );

      final freeButton = find.textContaining('Free,');
      expect(freeButton, findsOneWidget);
      await tester.tap(freeButton);
      expect(tappedStart, DateTime.utc(2026, 12, 27, 4, 45));
    });
  });
}
