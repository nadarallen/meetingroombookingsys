import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/core/theme/app_theme.dart';
import 'package:meeting_room_booking/core/utils/room_availability.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_dashboard_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/booking_list_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/widgets/booking_form.dart';
import 'package:meeting_room_booking/features/home/presentation/pages/home_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/widgets/day_schedule.dart';
import 'package:meeting_room_booking/features/rooms/presentation/widgets/room_list_tile.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {}

void main() {
  final fixedNow = DateTime.utc(2026, 6, 15, 10, 0);

  testWidgets('RoomListTile shows icon for Busy and wraps cleanly at 2.0x',
      (tester) async {
    final room = Room(
      id: 'r1',
      name: 'Boardroom Alpha With A Very Long Name',
      capacity: 12,
      location: 'Floor 3, Quiet Zone',
      isActive: true,
    );
    final settings = AppSettings.defaults();
    final availability = RoomAvailability(
      status: RoomAvailabilityStatus.busy,
      until: fixedNow.add(const Duration(hours: 1)),
      freeDuration: Duration.zero,
      dayStart: fixedNow.subtract(const Duration(hours: 1)),
      dayEnd: fixedNow.add(const Duration(hours: 8)),
      nextFreeStart: null,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 800),
            textScaler: TextScaler.linear(2.0),
          ),
          child: Scaffold(
            body: RoomListTile(
              room: room,
              availability: availability,
              bookings: const [],
              settings: settings,
              now: fixedNow,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.circle), findsOneWidget);
    expect(find.textContaining('Busy until'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DaySchedule caps long free block at 96 px and shows Book',
      (tester) async {
    final settings = AppSettings.defaults();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: DaySchedule(
              selectedDay: DateTime.utc(2026, 6, 15),
              onSelectDay: (_) {},
              bookings: const [],
              settings: settings,
              now: fixedNow,
              onBookSlot: (_, __) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Book'), findsOneWidget);
    final btn = tester.getSize(find.byType(OutlinedButton).first);
    expect(btn.height, lessThanOrEqualTo(96.0));
    expect(btn.height, greaterThanOrEqualTo(48.0));
  });

  for (final width in [360.0, 800.0, 1280.0]) {
    testWidgets(
        'HomePage, LoginPage, BookingListPage, AdminDashboardPage at ${width}px and 2.0x text',
        (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo = FakeAuthRepository(initialUser: aUser(role: 'admin'));
      final auth = AuthViewModel(repo, prefs)..init();
      final db = _MockLocalDatabase();
      final room = Room(
        id: 'r1',
        name: 'Boardroom',
        capacity: 4,
        location: 'Floor 1',
        isActive: true,
      );
      final booking = Booking(
        id: 'b1',
        roomId: room.id,
        userId: aUser().uid,
        startTime: fixedNow.add(const Duration(hours: 1)),
        endTime: fixedNow.add(const Duration(hours: 2)),
        title: 'Design review',
      );
      when(() => db.getRooms()).thenAnswer((_) async => [room]);
      when(() => db.getBookings(roomId: any(named: 'roomId')))
          .thenAnswer((_) async => [booking]);
      final syncManager = _MockSyncManager();
      when(() => syncManager.appSettings).thenReturn(AppSettings.defaults());
      when(() => syncManager.appSettingsListenable)
          .thenReturn(ValueNotifier(AppSettings.defaults()));
      addTearDown(repo.dispose);
      addTearDown(auth.dispose);

      // The text proves that the page's own data is on screen, not a placeholder.
      for (final (page, content) in <(Widget, String)>[
        (HomePage(clock: () => fixedNow), 'Design review'),
        (const LoginPage(), 'Sign in'),
        (BookingListPage(clock: () => fixedNow), 'Design review'),
        (AdminDashboardPage(clock: () => fixedNow), 'Boardroom'),
        (
          Scaffold(
            body: BookingForm(
              rooms: [
                room,
              ],
              submitLabel: 'Book',
              submitIcon: Icons.check,
              clock: () => fixedNow,
              onSubmit: (_, __, ___, ____, _____) async {},
            ),
          ),
          'Boardroom'
        ),
      ]) {
        await pumpWithProviders(
          tester,
          MediaQuery(
            data: MediaQueryData(
              size: Size(width, 900),
              textScaler: const TextScaler.linear(2.0),
            ),
            child: page,
          ),
          authViewModel: auth,
          localDatabase: db,
          syncManager: syncManager,
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expect(
          find.textContaining(content),
          findsWidgets,
          reason: '${page.runtimeType} at $width px',
        );
      }
    });
  }
}
