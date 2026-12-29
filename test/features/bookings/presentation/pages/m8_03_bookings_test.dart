import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/booking_exceptions.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/booking_list_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/edit_booking_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/new_booking_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/viewmodels/booking_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/widgets/booking_form.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../../../../helpers/fixtures.dart';
import '../../../../helpers/pump_app.dart';
import '../../../../helpers/site_time.dart';

class _MockDb extends Mock implements LocalDatabase {}

class _MockSync extends Mock implements DatabaseSyncManager {}

class _MockAuth extends Mock implements AuthViewModel {}

void main() {
  setUpAll(() {
    registerFallbackValue(aBooking());
  });

  late _MockDb db;
  late _MockSync sync;
  late _MockAuth auth;

  setUp(() {
    db = _MockDb();
    sync = _MockSync();
    auth = _MockAuth();
    when(() => auth.user).thenReturn(aUser(uid: 'u1'));
    when(() => sync.appSettings).thenReturn(AppSettings.defaults());
    when(() => db.getRooms()).thenAnswer((_) async => [
          aRoom(id: 'r1', name: 'Huddle', capacity: 4),
          aRoom(id: 'r2', name: 'Boardroom', capacity: 10),
        ]);
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => []);
    when(() => db.hasBookingConflict(any())).thenAnswer((_) async => false);
  });

  test(
      'groupBookingsBySiteDay groups across midnight and month end in site time',
      () {
    const settings = AppSettings(siteUtcOffsetMinutes: 330); // UTC+05:30
    final nowUtc = DateTime.utc(2026, 6, 30, 19, 0); // 2026-07-01 00:30 site
    final b1 = aBooking(
      id: 'b1',
      startTime: DateTime.utc(2026, 6, 30, 18, 0), // 2026-06-30 23:30 site
      endTime: DateTime.utc(2026, 6, 30, 18, 30),
    );
    final b2 = aBooking(
      id: 'b2',
      startTime: DateTime.utc(2026, 6, 30, 19, 30), // 2026-07-01 01:00 site
      endTime: DateTime.utc(2026, 6, 30, 20, 0),
    );

    final groups = groupBookingsBySiteDay([b1, b2], settings, nowUtc);
    expect(groups.length, 2);
    expect(groups[0].heading, 'Tue, 30 Jun');
    expect(groups[1].heading, 'Today');
  });

  test('bookingRowStatusLabel returns plain words for non-confirmed states',
      () {
    expect(
      bookingRowStatusLabel(aBooking(status: BookingStatus.confirmed)),
      isNull,
    );
    expect(
      bookingRowStatusLabel(aBooking(status: BookingStatus.pending)),
      'Waiting for approval',
    );
    expect(
      bookingRowStatusLabel(aBooking(
          status: BookingStatus.confirmed, syncStatus: SyncStatus.pendingUp)),
      'Waiting to be sent',
    );
    expect(
      bookingRowStatusLabel(aBooking(
          status: BookingStatus.confirmed, syncStatus: SyncStatus.failed)),
      'Not sent',
    );
    expect(
      bookingRowStatusLabel(aBooking(status: BookingStatus.cancelled)),
      'Cancelled',
    );
    expect(
      bookingRowStatusLabel(aBooking(status: BookingStatus.noShow)),
      'Missed',
    );
  });

  testWidgets(
      'someone-was-faster keeps entries and offers next free and alt room',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    when(() => sync.createBooking(any()))
        .thenThrow(BookingConflictException('Taken'));
    final vm = BookingViewModel(
      syncManager: sync,
      localDatabase: db,
      currentUserId: () => 'u1',
    );

    await pumpWithProviders(
      tester,
      NewBookingPage(
        initialRoomId: 'r1',
        initialStart: siteTime(2026, 6, 18, 10, 0),
        clock: () => siteTime(2026, 6, 15, 9, 0),
      ),
      authViewModel: auth,
      localDatabase: db,
      syncManager: sync,
      extraProviders: [
        ChangeNotifierProvider<BookingViewModel>.value(value: vm)
      ],
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title (optional)'),
      'Keep my title',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create booking'));
    await tester.pumpAndSettle();

    expect(find.text('Someone else booked this time first.'), findsOneWidget);
    expect(find.text('Keep my title'), findsOneWidget);
    expect(find.text('Try Boardroom'), findsOneWidget);
  });

  testWidgets('editing a booking keeps a past start time', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final now = siteTime(2026, 6, 15, 11, 0);
    final booking = aBooking(
      id: 'b-past',
      roomId: 'r1',
      userId: 'u1',
      startTime: siteTime(2026, 6, 15, 10, 0),
      endTime: siteTime(2026, 6, 15, 11, 0),
      status: BookingStatus.confirmed,
    );
    final vm = BookingViewModel(
      syncManager: sync,
      localDatabase: db,
      currentUserId: () => 'u1',
    );
    await pumpWithProviders(
      tester,
      EditBookingPage(booking: booking, clock: () => now),
      authViewModel: auth,
      localDatabase: db,
      syncManager: sync,
      extraProviders: [
        ChangeNotifierProvider<BookingViewModel>.value(value: vm)
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('Start time is in the past.'), findsNothing);
  });

  testWidgets(
      '360 dp at 200% text with keyboard open keeps save visible in dark mode',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);

    await pumpWithProviders(
      tester,
      Theme(
        data: ThemeData.dark(),
        child: Scaffold(
          body: BookingForm(
            rooms: [aRoom(id: 'r1', name: 'Huddle')],
            submitLabel: 'Create booking',
            submitIcon: Icons.check,
            clock: () => siteTime(2026, 6, 15, 10, 0),
            onSubmit: (_, __, ___, ____, _____) async {},
          ),
        ),
      ),
      localDatabase: db,
      syncManager: sync,
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, 'Create booking'), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });
}
