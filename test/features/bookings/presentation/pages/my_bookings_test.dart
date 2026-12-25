import 'package:flutter/material.dart';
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
  final longTitle = 'Quarterly planning ' * 5;

  Future<void> pump(WidgetTester tester, {String? filter}) async {
    final db = _MockLocalDatabase();
    when(() => db.getRooms())
        .thenAnswer((_) async => [aRoom(id: 'room-1', name: 'Huddle')]);
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => [
              aBooking(
                  id: 'next',
                  title: longTitle,
                  startTime: DateTime(2035, 1, 1, 9)),
              aBooking(
                  id: 'past',
                  title: 'Old review',
                  startTime: DateTime(2020, 1, 1, 9)),
              aBooking(
                  id: 'gone',
                  title: 'Called off',
                  status: BookingStatus.cancelled,
                  startTime: DateTime(2035, 2, 1, 9)),
              aBooking(
                  id: 'theirs',
                  userId: 'user-2',
                  title: 'Someone else',
                  startTime: DateTime(2035, 1, 1, 9)),
            ]);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    await pumpWithProviders(
      tester,
      BookingListPage(filter: filter),
      authViewModel: auth,
      localDatabase: db,
      syncManager: _MockSyncManager(),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows only my upcoming bookings with room and times',
      (tester) async {
    useSmallPhone(tester);
    await pump(tester);

    expect(find.text(longTitle), findsOneWidget);
    expect(find.text('Huddle'), findsOneWidget);
    expect(find.text('9:00 AM - 10:00 AM'), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Someone else'), findsNothing);
    expect(find.text('Old review'), findsNothing);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets('the history filter shows past and cancelled without actions',
      (tester) async {
    useSmallPhone(tester);
    await pump(tester, filter: 'history');

    expect(find.text('Old review'), findsOneWidget);
    expect(find.text('Called off'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Someone else'), findsNothing);
    expect(find.byTooltip('Booking actions'), findsNothing);
  });

  testWidgets('long title at 200% text does not overflow', (tester) async {
    useSmallPhone(tester, textScale: 2);
    await pump(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(Card), findsOneWidget);
  });
}
