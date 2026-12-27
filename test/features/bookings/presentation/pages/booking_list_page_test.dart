import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/booking_list_page.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/screen.dart';
import '../../../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {
  _MockSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
  }
}

void main() {
  late _MockLocalDatabase localDb;
  late _MockSyncManager syncManager;

  setUp(() {
    localDb = _MockLocalDatabase();
    syncManager = _MockSyncManager();
  });

  group('BookingListPage', () {
    testWidgets('renders empty state when no bookings exist', (tester) async {
      when(() => localDb.getBookings(roomId: any(named: 'roomId')))
          .thenAnswer((_) async => []);

      await pumpWithProviders(
        tester,
        const BookingListPage(),
        localDatabase: localDb,
        syncManager: syncManager,
      );
      await tester.pumpAndSettle();

      expect(find.text('No bookings yet.'), findsOneWidget);
    });

    testWidgets('renders bookings sorted by startTime', (tester) async {
      final t0 = DateTime.utc(2026, 6, 15, 9, 0);
      when(() => localDb.getBookings(roomId: any(named: 'roomId'))).thenAnswer(
        (_) async => [
          aBooking(
            id: 'b-second',
            title: 'Afternoon Retrospective',
            startTime: t0.add(const Duration(hours: 4)),
            endTime: t0.add(const Duration(hours: 5)),
          ),
          aBooking(
            id: 'b-first',
            title: 'Morning Standup',
            startTime: t0,
            endTime: t0.add(const Duration(hours: 1)),
          ),
        ],
      );

      await pumpWithProviders(
        tester,
        const BookingListPage(),
        localDatabase: localDb,
        syncManager: syncManager,
      );
      await tester.pumpAndSettle();
      // The fixtures are dated in the past, so they are listed under History.
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();

      final firstTop = tester.getTopLeft(find.text('Morning Standup')).dy;
      final secondTop =
          tester.getTopLeft(find.text('Afternoon Retrospective')).dy;
      // History is newest first.
      expect(secondTop, lessThan(firstTop));
    });

    testWidgets(
        'B1: confirmed booking in check-in window shows Check in and calls checkInBooking',
        (tester) async {
      useSmallPhone(tester, textScale: 2);
      final now = DateTime(2026, 6, 15, 9, 0);
      final booking = aBooking(
        id: 'b-checkin',
        userId: 'user-1',
        status: BookingStatus.confirmed,
        startTime: now,
        endTime: now.add(const Duration(hours: 1)),
      );
      when(() => syncManager.appSettings).thenReturn(AppSettings.defaults());
      when(() => localDb.getBookings(roomId: any(named: 'roomId')))
          .thenAnswer((_) async => [booking]);
      when(() => localDb.getBookingById('b-checkin'))
          .thenAnswer((_) async => booking);
      when(() =>
              syncManager.checkInBooking('b-checkin', now: any(named: 'now')))
          .thenAnswer((_) async {});

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo = FakeAuthRepository(initialUser: aUser());
      final auth = AuthViewModel(repo, prefs)..init();
      addTearDown(repo.dispose);
      addTearDown(auth.dispose);

      await pumpWithProviders(
        tester,
        BookingListPage(clock: () => now),
        authViewModel: auth,
        localDatabase: localDb,
        syncManager: syncManager,
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final checkInButton = find.text('Check in');
      expect(checkInButton, findsOneWidget);
      await tester.ensureVisible(checkInButton);
      await tester.pumpAndSettle();
      await tester.tap(checkInButton);
      await tester.pumpAndSettle();

      verify(() =>
              syncManager.checkInBooking('b-checkin', now: any(named: 'now')))
          .called(1);
      expect(find.text('Checked in'), findsOneWidget);
    });
  });
}
