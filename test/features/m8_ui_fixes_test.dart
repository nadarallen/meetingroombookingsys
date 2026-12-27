import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/amenity.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/core/database/sync_coordinator.dart';
import 'package:meeting_room_booking/core/network/remote_api.dart';
import 'package:meeting_room_booking/core/utils/room_availability.dart';
import 'package:meeting_room_booking/core/utils/site_time.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_analytics_page.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/home/presentation/pages/home_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_detail_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/viewmodels/room_list_view_model.dart';
import 'package:meeting_room_booking/features/rooms/presentation/widgets/day_schedule.dart';
import 'package:meeting_room_booking/features/rooms/presentation/widgets/room_filter_chips.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

class _MockRemoteApi extends Mock implements RemoteApi {}

class _MockAuthViewModel extends Mock implements AuthViewModel {}

class _MockStorageService extends Mock implements StorageService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase db;
  late _MockRemoteApi api;
  late DatabaseSyncManager syncManager;
  late _MockAuthViewModel auth;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = await testWidgetLocalDatabase();
    api = _MockRemoteApi();
    when(() => api.fetchRooms()).thenAnswer((_) async => const []);
    when(() => api.fetchAmenities()).thenAnswer((_) async => const []);
    when(() => api.fetchMyBookings()).thenAnswer((_) async => const []);
    when(() => api.fetchBookings(
          roomId: any(named: 'roomId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
        )).thenAnswer((_) async => const []);
    when(() => api.fetchSettings())
        .thenAnswer((_) async => AppSettings.defaults());

    syncManager = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: api,
    );

    auth = _MockAuthViewModel();
    when(() => auth.user).thenReturn(
      UserProfile(
        uid: 'u1',
        email: 'asha@example.com',
        fullName: 'Asha Example',
        employeeId: 'E001',
        department: 'Engineering',
        role: 'member',
      ),
    );
    when(() => auth.isAdmin).thenReturn(false);
    when(() => auth.isAuthenticated).thenReturn(true);
    when(() => auth.logout()).thenAnswer((_) async => true);
    when(() => auth.errorMessage).thenReturn(null);
    when(() => auth.infoMessage).thenReturn(null);
  });

  tearDown(() async {
    await syncManager.dispose();
    await db.close();
  });

  group('A: AppSettings from server and persisted across restart', () {
    test('opening hours 7 to 22 persist across restart without connection',
        () async {
      final prefs = await SharedPreferences.getInstance();
      when(() => api.fetchSettings()).thenAnswer(
        (_) async => const AppSettings(
          businessStartHour: 7,
          businessEndHour: 22,
          siteUtcOffsetMinutes: 0,
        ),
      );
      final manager1 = DatabaseSyncManager(
        localDatabase: db,
        remoteApi: api,
        preferences: prefs,
      );
      await manager1.initialize();
      expect(manager1.appSettings.businessStartHour, 7);
      expect(manager1.appSettings.businessEndHour, 22);
      await manager1.dispose();

      // Restart without connection: remoteApi throws, cached settings load.
      when(() => api.fetchSettings()).thenThrow(Exception('offline'));
      final manager2 = DatabaseSyncManager(
        localDatabase: db,
        remoteApi: api,
        preferences: prefs,
      );
      await manager2.loadCachedSettings();
      expect(manager2.appSettings.businessStartHour, 7);
      expect(manager2.appSettings.businessEndHour, 22);
      await manager2.dispose();
    });

    test(
        'RoomListViewModel uses syncManager.appSettings and listens to updates',
        () async {
      when(() => api.fetchSettings()).thenAnswer(
        (_) async => const AppSettings(
          businessStartHour: 7,
          businessEndHour: 22,
        ),
      );
      await syncManager.initialize();

      final vm = RoomListViewModel(
        localDatabase: db,
        syncManager: syncManager,
        storageService: _MockStorageService(),
      );
      await vm.load();
      expect(vm.settings.businessStartHour, 7);
      expect(vm.settings.businessEndHour, 22);
      vm.dispose();
    });
  });

  group('B: Site time helper and availability/schedule', () {
    test(
        'siteDate and startOfSiteDay handle offsets 330, 0, -300 across UTC date boundary',
        () {
      // 2026-06-18 20:00 UTC:
      // - At +330 (IST): 2026-06-19 01:30
      // - At 0 (UTC): 2026-06-18 20:00
      // - At -300 (EST): 2026-06-18 15:00
      final now = DateTime.utc(2026, 6, 18, 20, 0);

      const ist = AppSettings(siteUtcOffsetMinutes: 330);
      expect(siteDate(now, ist), DateTime.utc(2026, 6, 19));
      expect(
        startOfSiteDay(now, ist, hour: 7),
        DateTime.utc(2026, 6, 19, 1, 30),
      );

      const utc = AppSettings(siteUtcOffsetMinutes: 0);
      expect(siteDate(now, utc), DateTime.utc(2026, 6, 18));
      expect(
        startOfSiteDay(now, utc, hour: 7),
        DateTime.utc(2026, 6, 18, 7, 0),
      );

      const est = AppSettings(siteUtcOffsetMinutes: -300);
      expect(siteDate(now, est), DateTime.utc(2026, 6, 18));
      expect(
        startOfSiteDay(now, est, hour: 7),
        DateTime.utc(2026, 6, 18, 12, 0),
      );
    });

    test('evaluateRoomAvailability and buildDayScheduleSlots use site time',
        () {
      const settings = AppSettings(
        businessStartHour: 8,
        businessEndHour: 18,
        siteUtcOffsetMinutes: -300,
      );
      // 2026-06-18 14:00 UTC == 09:00 site time (inside 08:00-18:00).
      final now = DateTime.utc(2026, 6, 18, 14, 0);
      final avail = evaluateRoomAvailability(
        bookings: const [],
        settings: settings,
        now: now,
      );
      expect(avail.status, RoomAvailabilityStatus.free);
      expect(avail.dayStart, DateTime.utc(2026, 6, 18, 13, 0));
      expect(avail.dayEnd, DateTime.utc(2026, 6, 18, 23, 0));

      final slots = buildDayScheduleSlots(
        day: siteDate(now, settings),
        bookings: const [],
        settings: settings,
        now: now,
      );
      expect(slots.first.start, DateTime.utc(2026, 6, 18, 13, 0));
      expect(slots.last.end, DateTime.utc(2026, 6, 18, 23, 0));
    });
  });

  group('C: RoomDetailPage sync state and horizon', () {
    testWidgets('never synced shows Connect to see this day and no slots',
        (tester) async {
      await db.upsertRoom(Room(
        id: 'r1',
        name: 'Boardroom',
        capacity: 10,
        location: 'Floor 1',
      ));

      DateTime clock() => DateTime.utc(2026, 6, 18, 10, 0);

      await tester.pumpWidget(
        MaterialApp(
          home: MultiProvider(
            providers: [
              Provider<LocalDatabase>.value(value: db),
              Provider<DatabaseSyncManager>.value(value: syncManager),
              ChangeNotifierProvider<AuthViewModel>.value(value: auth),
            ],
            child: RoomDetailPage(roomId: 'r1', clock: clock),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connect to see this day'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Book'), findsNothing);
    });

    testWidgets('synced shows slots and a booking 20 days ahead is on its day',
        (tester) async {
      DateTime clock() => DateTime.utc(2026, 6, 18, 10, 0);
      final room = Room(
        id: 'r1',
        name: 'Boardroom',
        capacity: 10,
        location: 'Floor 1',
      );
      final futureBooking = Booking(
        id: 'b-future',
        roomId: 'r1',
        userId: 'u1',
        title: 'Future Sync',
        startTime: DateTime.utc(2026, 7, 8, 9),
        endTime: DateTime.utc(2026, 7, 8, 10),
      );
      when(() => api.fetchRooms()).thenAnswer((_) async => [room]);
      when(() => api.fetchBookings(
            roomId: any(named: 'roomId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
          )).thenAnswer((_) async => [futureBooking]);
      when(() => api.fetchSettings()).thenAnswer(
        (_) async => const AppSettings(bookingHorizonDays: 30),
      );
      final testSyncManager = DatabaseSyncManager(
        localDatabase: db,
        remoteApi: api,
        clock: clock,
      );
      addTearDown(testSyncManager.dispose);
      await testSyncManager.initialize();
      await testSyncManager.syncFromCloud();

      await tester.pumpWidget(
        MaterialApp(
          home: MultiProvider(
            providers: [
              Provider<LocalDatabase>.value(value: db),
              Provider<DatabaseSyncManager>.value(value: testSyncManager),
              ChangeNotifierProvider<AuthViewModel>.value(value: auth),
            ],
            child: RoomDetailPage(roomId: 'r1', clock: clock),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Today'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Connect to see this day'), findsNothing);
      expect(find.textContaining('Free,'), findsWidgets);

      final day20Chip = find.widgetWithText(ChoiceChip, 'Wed, 8 Jul');
      await tester.scrollUntilVisible(
        day20Chip,
        200,
        scrollable: find
            .descendant(
              of: find.byType(DaySchedule),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(day20Chip);
      await tester.pumpAndSettle();

      expect(find.text('Future Sync'), findsWidgets);
    });
  });

  group('D: HomePage refreshes when SyncCoordinator completes', () {
    testWidgets('sign in on empty device shows rooms as soon as sync ends',
        (tester) async {
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: auth,
      );

      when(() => api.fetchRooms()).thenAnswer(
        (_) async => [
          Room(
            id: 'r1',
            name: 'Alpha Room',
            capacity: 6,
            location: 'Floor 1',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MultiProvider(
            providers: [
              Provider<LocalDatabase>.value(value: db),
              Provider<DatabaseSyncManager>.value(value: syncManager),
              ChangeNotifierProvider<SyncCoordinator>.value(value: coordinator),
              ChangeNotifierProvider<AuthViewModel>.value(value: auth),
            ],
            child: HomePage(clock: () => DateTime.utc(2026, 6, 18, 10, 0)),
          ),
        ),
      );
      await tester.pump();

      await coordinator.refresh(force: true);
      await tester.pumpAndSettle();

      expect(find.text('Alpha Room'), findsOneWidget);
      coordinator.dispose();
    });
  });

  group('E: Sign-out from Home warns about unsent bookings', () {
    testWidgets(
        'Home sign-out shows Unsent bookings dialog when pending exists',
        (tester) async {
      await db.upsertBooking(Booking(
        id: 'b-pending',
        roomId: 'r1',
        userId: auth.user!.uid,
        title: 'Pending',
        startTime: DateTime.utc(2026, 6, 18, 12),
        endTime: DateTime.utc(2026, 6, 18, 13),
        syncStatus: SyncStatus.pendingUp,
      ));

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => MultiProvider(
              providers: [
                Provider<LocalDatabase>.value(value: db),
                Provider<DatabaseSyncManager>.value(value: syncManager),
                ChangeNotifierProvider<AuthViewModel>.value(value: auth),
              ],
              child: HomePage(clock: () => DateTime.utc(2026, 6, 18, 10, 0)),
            ),
          ),
        ],
      );

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();

      expect(find.text('Unsent bookings'), findsOneWidget);
      verifyNever(() => auth.logout());
    });
  });

  group('F: Amenity names from local table', () {
    testWidgets('RoomFilterChips shows amenity names and omits unknown ids',
        (tester) async {
      await db.upsertAmenity(Amenity(id: 'am-1', name: 'Projector'));
      await db.upsertRoom(Room(
        id: 'r1',
        name: 'Boardroom',
        capacity: 10,
        location: 'Floor 1',
        amenityIds: ['am-1', 'am-missing'],
      ));

      final vm = RoomListViewModel(
        localDatabase: db,
        syncManager: syncManager,
        storageService: _MockStorageService(),
      );
      await vm.load();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoomFilterChips(vm: vm),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Projector'), findsOneWidget);
      expect(find.text('am-1'), findsNothing);
      expect(find.text('am-missing'), findsNothing);
      vm.dispose();
    });
  });

  group('G: Home reason line threshold', () {
    testWidgets(
        'Home shows location and only shows reason when booked >= 3 times',
        (tester) async {
      await db.upsertRoom(Room(
        id: 'r1',
        name: 'Boardroom',
        capacity: 12,
        location: 'Floor 2, Wing A',
      ));
      for (var i = 0; i < 3; i++) {
        await db.upsertBooking(Booking(
          id: 'b-$i',
          roomId: 'r1',
          userId: auth.user!.uid,
          title: 'Meeting $i',
          startTime: DateTime.utc(2026, 6, 10 + i, 9),
          endTime: DateTime.utc(2026, 6, 10 + i, 10),
        ));
      }

      await tester.pumpWidget(
        MaterialApp(
          home: MultiProvider(
            providers: [
              Provider<LocalDatabase>.value(value: db),
              Provider<DatabaseSyncManager>.value(value: syncManager),
              ChangeNotifierProvider<AuthViewModel>.value(value: auth),
            ],
            child: HomePage(clock: () => DateTime.utc(2026, 6, 18, 10, 0)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
          find.textContaining('12 people · Floor 2, Wing A'), findsOneWidget);
      expect(find.text('You book this room often'), findsOneWidget);
    });
  });

  group('AdminAnalyticsPage site time', () {
    testWidgets(
        'counts 02:30 UTC booking in site hour (21 at -300, 8 at 330) and site date',
        (tester) async {
      final room = Room(
        id: 'r1',
        name: 'Boardroom',
        capacity: 10,
        location: 'Floor 1',
      );
      final booking = Booking(
        id: 'b1',
        roomId: 'r1',
        userId: 'u1',
        title: 'Early UTC',
        startTime: DateTime.utc(2026, 6, 18, 2, 30),
        endTime: DateTime.utc(2026, 6, 18, 3, 30),
        status: BookingStatus.confirmed,
      );
      when(() => api.fetchRooms()).thenAnswer((_) async => [room]);
      when(() => api.fetchBookings(
            roomId: any(named: 'roomId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
          )).thenAnswer((_) async => [booking]);
      DateTime clock() => DateTime.utc(2026, 6, 18, 12, 0);

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final width in [360.0, 1000.0]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;

        for (final entry in [
          (offset: -300, expectedHour: '21', expectedDate: '2026-06-17'),
          (offset: 330, expectedHour: '8', expectedDate: '2026-06-18'),
        ]) {
          when(() => api.fetchSettings()).thenAnswer(
            (_) async => AppSettings(siteUtcOffsetMinutes: entry.offset),
          );
          await syncManager.initialize();
          await syncManager.syncFromCloud();

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: MultiProvider(
                  providers: [
                    Provider<LocalDatabase>.value(value: db),
                    Provider<DatabaseSyncManager>.value(value: syncManager),
                  ],
                  child: AdminAnalyticsPage(
                    key: ValueKey('${width}_${entry.offset}'),
                    clock: clock,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final lineChart = tester.widget<LineChart>(find.byType(LineChart));
          final spots = lineChart.data.lineBarsData.first.spots;
          expect(spots, hasLength(1));
          expect(
            spots.first.x,
            DateTime.parse(entry.expectedDate)
                .millisecondsSinceEpoch
                .toDouble(),
          );

          final gridFinder = find.byType(GridView);
          await tester.scrollUntilVisible(
            gridFinder,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();

          for (var h = 0; h < 24; h++) {
            expect(
              find.descendant(of: gridFinder, matching: find.text('$h')),
              findsOneWidget,
            );
          }

          final expectedHourFinder = find.descendant(
            of: gridFinder,
            matching: find.text(entry.expectedHour),
          );
          final hourCell = tester.widget<Container>(
            find
                .ancestor(
                  of: expectedHourFinder,
                  matching: find.byType(Container),
                )
                .first,
          );
          final decoration = hourCell.decoration! as BoxDecoration;
          final colorScheme = Theme.of(
            tester.element(expectedHourFinder),
          ).colorScheme;
          expect(decoration.color, colorScheme.primary);

          final utcHourFinder = find.descendant(
            of: gridFinder,
            matching: find.text('2'),
          );
          final utcCell = tester.widget<Container>(
            find
                .ancestor(
                  of: utcHourFinder,
                  matching: find.byType(Container),
                )
                .first,
          );
          final utcDecoration = utcCell.decoration! as BoxDecoration;
          expect(utcDecoration.color, isNot(colorScheme.primary));
        }
      }
    });
  });
}
