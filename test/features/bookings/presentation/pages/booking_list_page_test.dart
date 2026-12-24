import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/booking_list_page.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {}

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
      expect(firstTop, lessThan(secondTop));
    });
  });
}
