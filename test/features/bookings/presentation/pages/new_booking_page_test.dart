import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/new_booking_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/viewmodels/booking_view_model.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  late BookingViewModel bookingVm;
  late FakeAuthRepository authRepo;
  late AuthViewModel authVm;

  setUpAll(() {
    registerFallbackValue(aBooking());
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    localDb = _MockLocalDatabase();
    syncManager = _MockSyncManager();
    when(() => localDb.getRooms()).thenAnswer(
        (_) async => [aRoom(id: 'room-1', name: 'Boardroom Alpha')]);

    authRepo = FakeAuthRepository(initialUser: aUser());
    authVm = AuthViewModel(authRepo, prefs)..init();
    bookingVm = BookingViewModel(
      syncManager: syncManager,
      localDatabase: localDb,
      currentUserId: () => 'user-1',
    );
  });

  tearDown(() {
    bookingVm.dispose();
    authVm.dispose();
    authRepo.dispose();
  });

  testWidgets('initialStart pre-fills start time and ignores null',
      (tester) async {
    final start = DateTime(2026, 6, 18, 11, 0);
    await pumpWithProviders(
      tester,
      NewBookingPage(
        initialRoomId: 'r1',
        initialStart: start,
        clock: () => DateTime(2026, 6, 15, 9, 0),
      ),
      authViewModel: authVm,
      localDatabase: localDb,
      syncManager: syncManager,
      extraProviders: [
        ChangeNotifierProvider<BookingViewModel>.value(value: bookingVm),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('11:00 AM to 12:00 PM'), findsOneWidget);
  });

  testWidgets('offline submit shows the saved-on-this-device snackbar',
      (tester) async {
    when(() => syncManager.createBooking(any())).thenAnswer((invocation) async {
      final dynamic b = invocation.positionalArguments.first;
      when(() => localDb.getBookingById(any())).thenAnswer((_) async => b);
    });
    when(() => localDb.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => []);

    await pumpWithProviders(
      tester,
      Navigator(
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => NewBookingPage(
            clock: () => DateTime(2030, 1, 1, 10),
          ),
        ),
      ),
      authViewModel: authVm,
      localDatabase: localDb,
      syncManager: syncManager,
      extraProviders: [
        ChangeNotifierProvider<BookingViewModel>.value(value: bookingVm),
      ],
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title (optional)'),
      'Offline Sync Check',
    );
    final createButton = find.widgetWithText(FilledButton, 'Create Booking');
    await tester.ensureVisible(createButton);
    await tester.tap(createButton);
    await tester.pump();
    await tester.pump();

    expect(
        find.text(
            "Saved on this device. It will sync when you're back online."),
        findsOneWidget);
  });
}
