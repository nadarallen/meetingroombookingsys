import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/utils/room_availability.dart';
import 'package:meeting_room_booking/core/utils/site_time.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/widgets/check_in_control.dart';
import 'package:meeting_room_booking/features/rooms/presentation/widgets/room_list_tile.dart';
import 'package:meeting_room_booking/shared/widgets/day_bar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../helpers/test_helpers.dart';

class _MockSyncManager extends Mock implements DatabaseSyncManager {}

class _MockLocalDb extends Mock implements LocalDatabase {}

class _MockAuthViewModel extends Mock implements AuthViewModel {}

void main() {
  group('RoomListTile DayBar site time', () {
    for (final offset in [330, 0, -300]) {
      testWidgets(
          'computes dayStart and dayEnd as UTC moments for offset $offset',
          (tester) async {
        final settings = AppSettings.defaults().copyWith(
          siteUtcOffsetMinutes: offset,
        );
        // Pick a UTC instant whose site date differs from its UTC date for
        // non-zero offsets: 22:00 UTC is next day at +330; 02:00 UTC is prev day at -300.
        final now = offset >= 0
            ? DateTime.utc(2026, 6, 15, 22, 0)
            : DateTime.utc(2026, 6, 15, 2, 0);

        final room = aRoom();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RoomListTile(
                room: room,
                availability: evaluateRoomAvailability(
                  bookings: const [],
                  now: now,
                  settings: settings,
                ),
                bookings: const [],
                settings: settings,
                now: now,
                onTap: () {},
              ),
            ),
          ),
        );

        final dayBar = tester.widget<DayBar>(find.byType(DayBar));
        expect(
          dayBar.dayStart.toUtc(),
          startOfSiteDay(now, settings, hour: settings.businessStartHour),
        );
        expect(
          dayBar.dayEnd.toUtc(),
          startOfSiteDay(now, settings, hour: settings.businessEndHour),
        );
      });
    }
  });

  group('CheckInControl site time', () {
    testWidgets('formats Check-in opens at in site time for offset -300',
        (tester) async {
      final settings = AppSettings.defaults().copyWith(
        siteUtcOffsetMinutes: -300,
        confirmationMode: ConfirmationMode.autoConfirmCheckIn,
      );
      final syncManager = _MockSyncManager();
      when(() => syncManager.appSettings).thenReturn(settings);

      final booking = aBooking(
        startTime: DateTime.utc(2026, 6, 15, 19, 0),
        endTime: DateTime.utc(2026, 6, 15, 20, 0),
        status: BookingStatus.confirmed,
        checkedIn: false,
      );

      final auth = _MockAuthViewModel();
      when(() => auth.user).thenReturn(aUser());

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<DatabaseSyncManager>.value(value: syncManager),
            Provider<LocalDatabase>.value(value: _MockLocalDb()),
            ChangeNotifierProvider<AuthViewModel>.value(value: auth),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(alwaysUse24HourFormat: false),
              child: Scaffold(
                body: CheckInControl(
                  booking: booking,
                  clock: () => DateTime.utc(2026, 6, 15, 18, 0),
                ),
              ),
            ),
          ),
        ),
      );

      // windowStart is 18:45 UTC = 13:45 at UTC-5 (1:45 PM).
      expect(find.text('Check-in opens at 1:45 PM'), findsOneWidget);
    });
  });
}
