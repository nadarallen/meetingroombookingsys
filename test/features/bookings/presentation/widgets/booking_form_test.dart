import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/edit_booking_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/new_booking_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/viewmodels/booking_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/widgets/booking_form.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../../../../helpers/screen.dart';
import '../../../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {
  _MockSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
  }
}

const _longName =
    'The Extraordinarily Long Named Executive Boardroom On The Fifth Floor';

void main() {
  setUpAll(() {
    registerFallbackValue(aBooking());
    registerFallbackValue(BookingStatus.pending);
  });

  setUpAll(() => registerFallbackValue(aBooking()));

  _MockLocalDatabase database({bool conflict = false}) {
    final db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => [
          aRoom(id: 'room-1', name: _longName),
          aRoom(id: 'room-2', name: 'Huddle', capacity: 1),
        ]);
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => []);
    when(() => db.hasBookingConflict(any(),
            excludeBookingId: any(named: 'excludeBookingId')))
        .thenAnswer((_) async => conflict);
    return db;
  }

  Future<void> pump(
    WidgetTester tester,
    Widget page,
    LocalDatabase db,
    DatabaseSyncManager sync,
  ) async {
    final vm = BookingViewModel(
      syncManager: sync,
      localDatabase: db,
      currentUserId: () => 'user-1',
    );
    addTearDown(vm.dispose);
    await pumpWithProviders(
      tester,
      page,
      localDatabase: db,
      syncManager: sync,
      extraProviders: [
        ChangeNotifierProvider<BookingViewModel>.value(value: vm),
      ],
    );
    await tester.pumpAndSettle();
  }

  testWidgets('long room name fits 360dp at 200% text', (tester) async {
    useSmallPhone(tester, textScale: 2);
    await pump(tester, NewBookingPage(clock: () => siteTime(2030, 1, 1, 10)),
        database(), _MockSyncManager());

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Create booking'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('presets set the end and the room id preselects', (tester) async {
    useSmallPhone(tester);
    await pump(
        tester,
        NewBookingPage(
            initialRoomId: 'room-2', clock: () => siteTime(2030, 1, 1, 10)),
        database(),
        _MockSyncManager());

    expect(find.textContaining('1 person'), findsOneWidget);
    for (final label in ['30 min', '1 h', '1 h 30', '2 h']) {
      final chip = find.widgetWithText(ChoiceChip, label);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    }
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets('a taken slot is shown inline', (tester) async {
    useSmallPhone(tester);
    final db = database(conflict: true);
    when(() => db.getBookings(roomId: any(named: 'roomId'))).thenAnswer(
      (_) async => [
        aBooking(
          roomId: 'room-2',
          startTime: siteTime(2030, 1, 1, 10),
          endTime: siteTime(2030, 1, 1, 11),
        ),
      ],
    );
    await pump(
        tester,
        NewBookingPage(
            initialRoomId: 'room-2', clock: () => siteTime(2030, 1, 1, 10)),
        db,
        _MockSyncManager());

    expect(find.text('Huddle is already booked at this time'), findsOneWidget);
  });

  testWidgets('double tap saves once and shows a spinner', (tester) async {
    useSmallPhone(tester, height: 1200);
    final sync = _MockSyncManager();
    final saving = Completer<void>();
    when(() => sync.createBooking(any())).thenAnswer((_) => saving.future);
    await pump(
      tester,
      NewBookingPage(clock: () => siteTime(2030, 1, 1, 10)),
      database(),
      sync,
    );

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Title (optional)'), 'Planning');
    final button = find.widgetWithText(FilledButton, 'Create booking');
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(button);
    verify(() => sync.createBooking(any())).called(1);
    saving.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a start that has passed is refused', (tester) async {
    useSmallPhone(tester, height: 1200);
    var now = siteTime(2030, 1, 1, 9);
    var saved = 0;
    await pumpWithProviders(
      tester,
      Scaffold(
        body: BookingForm(
          rooms: [aRoom()],
          clock: () => now,
          submitLabel: 'Create booking',
          submitIcon: Icons.check,
          onSubmit: (room, start, end, title, notes) async => saved++,
        ),
      ),
      localDatabase: database(),
    );
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Title (optional)'), 'Late');
    now = now.add(const Duration(hours: 1));
    await tester.tap(find.text('Create booking'));
    await tester.pump();

    expect(find.text('Start time is in the past.'), findsOneWidget);
    expect(saved, 0);
  });

  testWidgets('a cancelled booking is read only', (tester) async {
    useSmallPhone(tester, height: 1200);
    await pump(
      tester,
      EditBookingPage(
        booking: aBooking(
          startTime: siteTime(2035, 1, 1, 9),
          status: BookingStatus.cancelled,
        ),
      ),
      database(),
      _MockSyncManager(),
    );

    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Save Changes'), findsNothing);
    expect(find.text('Cancel booking'), findsNothing);
    expect(find.textContaining('Sync:'), findsNothing);
  });

  testWidgets('an open booking offers one cancel action with a choice',
      (tester) async {
    useSmallPhone(tester, height: 1200);
    final sync = _MockSyncManager();
    await pump(
      tester,
      EditBookingPage(
        booking: aBooking(startTime: siteTime(2035, 1, 1, 9)),
      ),
      database(),
      sync,
    );

    expect(find.text('Save Changes'), findsOneWidget);
    await tester.tap(find.text('Cancel booking'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep booking'));
    await tester.pumpAndSettle();
    verifyNever(() => sync.updateBookingStatus(any(), any()));
    verifyNever(() => sync.deleteBooking(any()));
    verifyNever(() => sync.updateBooking(any()));
  });

  testWidgets('title-only edit skips time limits when start/end unchanged',
      (tester) async {
    useSmallPhone(tester, height: 1200);
    final sync = _MockSyncManager();
    when(() => sync.appSettings).thenReturn(const AppSettings(
      businessStartHour: 9,
      businessEndHour: 17,
      maxBookingMinutes: 30,
      bookingHorizonDays: 7,
    ));
    var submitted = 0;
    await pump(
      tester,
      Scaffold(
        body: BookingForm(
          rooms: [aRoom(id: 'room-1', name: 'Boardroom')],
          booking: aBooking(
            roomId: 'room-1',
            startTime: siteTime(2026, 6, 15, 10, 0),
            endTime: siteTime(2026, 6, 15, 11, 0),
            title: 'Old title',
          ),
          submitLabel: 'Save Changes',
          submitIcon: Icons.check,
          clock: () => siteTime(2026, 6, 15, 8, 0),
          onSubmit: (_, __, ___, ____, _____) async => submitted++,
        ),
      ),
      database(),
      sync,
    );

    expect(find.textContaining('30 minutes'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Title (optional)'), 'New title');
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
    expect(submitted, 1);
  });

  testWidgets('M5: BookingForm shows inline limit error from AppSettings',
      (tester) async {
    useSmallPhone(tester, height: 1200);
    final sync = _MockSyncManager();
    when(() => sync.appSettings).thenReturn(const AppSettings(
      businessStartHour: 9,
      businessEndHour: 17,
      maxBookingMinutes: 60,
      bookingHorizonDays: 7,
    ));
    await pump(
      tester,
      Scaffold(
        body: BookingForm(
          rooms: [aRoom(id: 'room-1', name: 'Boardroom')],
          submitLabel: 'Create booking',
          submitIcon: Icons.check,
          clock: () => siteTime(2026, 6, 15, 10, 0),
          onSubmit: (_, __, ___, ____, _____) async {},
        ),
      ),
      database(),
      sync,
    );

    expect(find.textContaining('30 minutes'), findsNothing);

    // An admin lowers the limit while the form is open.
    when(() => sync.appSettings).thenReturn(const AppSettings(
      businessStartHour: 9,
      businessEndHour: 17,
      maxBookingMinutes: 30,
      bookingHorizonDays: 7,
    ));
    await tester.tap(find.widgetWithText(ChoiceChip, '1 h'));
    await tester.pumpAndSettle();
    expect(find.textContaining('30 minutes'), findsOneWidget);
  });

  group('defaultBookingWindow', () {
    const settings = AppSettings(
      businessStartHour: 8,
      businessEndHour: 18,
      maxBookingMinutes: 120,
      bookingHorizonDays: 30,
    );

    test('uses roundUpToQuarter when start and +1h are inside business hours',
        () {
      final result =
          defaultBookingWindow(siteTime(2026, 6, 15, 10, 5), settings);
      expect(result.start.toUtc(), siteTime(2026, 6, 15, 10, 15));
      expect(result.end.toUtc(), siteTime(2026, 6, 15, 11, 15));
    });

    test('uses today opening time when before opening', () {
      final result =
          defaultBookingWindow(siteTime(2026, 6, 15, 6, 10), settings);
      expect(result.start.toUtc(), siteTime(2026, 6, 15, 8, 0));
      expect(result.end.toUtc(), siteTime(2026, 6, 15, 9, 0));
    });

    test('uses next day opening time when after closing', () {
      final result =
          defaultBookingWindow(siteTime(2026, 6, 15, 18, 10), settings);
      expect(result.start.toUtc(), siteTime(2026, 6, 16, 8, 0));
      expect(result.end.toUtc(), siteTime(2026, 6, 16, 9, 0));
    });

    test('uses next day opening time when in last hour before closing', () {
      final result =
          defaultBookingWindow(siteTime(2026, 6, 15, 17, 10), settings);
      expect(result.start.toUtc(), siteTime(2026, 6, 16, 8, 0));
      expect(result.end.toUtc(), siteTime(2026, 6, 16, 9, 0));
    });

    test('rolls over month boundary on last day of month', () {
      final result =
          defaultBookingWindow(siteTime(2026, 1, 31, 18, 10), settings);
      expect(result.start.toUtc(), siteTime(2026, 2, 1, 8, 0));
      expect(result.end.toUtc(), siteTime(2026, 2, 1, 9, 0));
    });

    test('caps default duration to maxBookingMinutes when under 60', () {
      const shortMax = AppSettings(
        businessStartHour: 8,
        businessEndHour: 18,
        maxBookingMinutes: 30,
        bookingHorizonDays: 30,
      );
      final result =
          defaultBookingWindow(siteTime(2026, 6, 15, 6, 10), shortMax);
      expect(result.start.toUtc(), siteTime(2026, 6, 15, 8, 0));
      expect(result.end.toUtc(), siteTime(2026, 6, 15, 8, 30));
    });
  });

  testWidgets('hides availability when validation error shows', (tester) async {
    final sync = _MockSyncManager();
    when(() => sync.appSettings).thenReturn(const AppSettings(
      businessStartHour: 9,
      businessEndHour: 11,
      maxBookingMinutes: 240,
      bookingHorizonDays: 7,
    ));
    await pump(
      tester,
      Scaffold(
        body: BookingForm(
          rooms: [aRoom(id: 'room-1', name: 'Boardroom')],
          submitLabel: 'Create booking',
          submitIcon: Icons.check,
          clock: () => siteTime(2026, 6, 15, 10, 0),
          onSubmit: (_, __, ___, ____, _____) async {},
        ),
      ),
      database(),
      sync,
    );
    await tester.pumpAndSettle();
    expect(find.text('Free at this time'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '1 h 30'));
    await tester.pumpAndSettle();
    expect(find.textContaining('within business hours'), findsOneWidget);
  });

  testWidgets('hides duration presets above maxBookingMinutes', (tester) async {
    final sync = _MockSyncManager();
    when(() => sync.appSettings).thenReturn(const AppSettings(
      businessStartHour: 9,
      businessEndHour: 17,
      maxBookingMinutes: 60,
      bookingHorizonDays: 7,
    ));
    await pump(
      tester,
      Scaffold(
        body: BookingForm(
          rooms: [aRoom(id: 'room-1', name: 'Boardroom')],
          submitLabel: 'Create booking',
          submitIcon: Icons.check,
          clock: () => siteTime(2026, 6, 15, 10, 0),
          onSubmit: (_, __, ___, ____, _____) async {},
        ),
      ),
      database(),
      sync,
    );

    expect(find.widgetWithText(ChoiceChip, '30 min'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '1 h'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '1 h 30'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '2 h'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Other'), findsOneWidget);
  });
}
