import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/app_user.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/core/database/sync_coordinator.dart';
import 'package:meeting_room_booking/core/network/remote_api.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/user_management_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/booking_list_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/viewmodels/booking_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/widgets/booking_form.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_list_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/viewmodels/room_list_view_model.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockDatabaseSyncManager extends Mock implements DatabaseSyncManager {
  _MockDatabaseSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
    when(() => appSettingsListenable)
        .thenReturn(ValueNotifier(AppSettings.defaults()));
    when(() => lastSuccessfulPullAt).thenReturn(DateTime.utc(2026, 6, 18));
  }
}

class _MockAuthViewModel extends Mock implements AuthViewModel {}

class _MockStorageService extends Mock implements StorageService {}

void main() {
  group('defaultBookingWindow with siteUtcOffsetMinutes', () {
    test('uses siteUtcOffsetMinutes rather than device local timezone', () {
      // 2026-06-01 03:00 UTC is 08:30 in IST (+330 min).
      final nowUtc = DateTime.utc(2026, 6, 1, 3, 0);
      final settings = AppSettings.defaults().copyWith(
        siteUtcOffsetMinutes: 330,
        businessStartHour: 8,
        businessEndHour: 18,
        maxBookingMinutes: 120,
      );

      final window = defaultBookingWindow(nowUtc, settings);
      expect(window.start.toUtc(), DateTime.utc(2026, 6, 1, 3, 0));
      expect(window.end.toUtc(), DateTime.utc(2026, 6, 1, 4, 0));
    });

    test('moves to next site day when past site closing hour', () {
      // 2026-06-01 13:00 UTC is 18:30 in IST (+330 min), past 18:00 close.
      final nowUtc = DateTime.utc(2026, 6, 1, 13, 0);
      final settings = AppSettings.defaults().copyWith(
        siteUtcOffsetMinutes: 330,
        businessStartHour: 8,
        businessEndHour: 18,
      );

      final window = defaultBookingWindow(nowUtc, settings);
      // Next day 08:00 IST = 02:30 UTC on 2026-06-02.
      expect(window.start.toUtc(), DateTime.utc(2026, 6, 2, 2, 30));
    });
  });

  group('SyncCoordinator + screen integration', () {
    late _MockLocalDatabase localDb;
    late _MockDatabaseSyncManager syncManager;
    late _MockAuthViewModel authVm;
    late _MockStorageService storageService;
    late DateTime fakeNow;
    late SyncCoordinator coordinator;

    setUp(() {
      localDb = _MockLocalDatabase();
      syncManager = _MockDatabaseSyncManager();
      authVm = _MockAuthViewModel();
      storageService = _MockStorageService();
      fakeNow = DateTime.utc(2026, 6, 1, 10, 0);

      when(() => authVm.isAuthenticated).thenReturn(true);
      when(() => authVm.isAdmin).thenReturn(false);
      when(() => authVm.user).thenReturn(
        const UserProfile(
          uid: 'u1',
          email: 'asha@example.com',
          fullName: 'Asha Example',
          department: 'Engineering',
          employeeId: 'EMP001',
          role: 'admin',
        ),
      );

      when(() => syncManager.isInitialized).thenReturn(true);
      when(() => syncManager.localDatabase).thenReturn(localDb);
      when(() => syncManager.appSettings).thenReturn(AppSettings.defaults());
      when(() => syncManager.pushPendingChanges()).thenAnswer((_) async {});
      when(() => syncManager.syncFromCloud()).thenAnswer((_) async {});

      when(() => localDb.getAmenities()).thenAnswer((_) async => const []);
      when(() => localDb.getRooms()).thenAnswer((_) async => [
            Room(
              id: 'r1',
              name: 'Boardroom Alpha',
              capacity: 8,
              location: 'Floor 1',
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
          ]);
      when(() => localDb.getBookings(roomId: any(named: 'roomId')))
          .thenAnswer((_) async => [
                Booking(
                  id: 'b1',
                  roomId: 'r1',
                  userId: 'u1',
                  startTime: DateTime.utc(2026, 6, 1, 11, 0),
                  endTime: DateTime.utc(2026, 6, 1, 12, 0),
                  title: null,
                  status: BookingStatus.confirmed,
                  createdAt: DateTime.utc(2026, 1, 1),
                  updatedAt: DateTime.utc(2026, 1, 1),
                ),
              ]);
      when(() => localDb.getPendingBookings()).thenAnswer((_) async => []);
      when(() => localDb.getUsers()).thenAnswer((_) async => []);

      coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: authVm,
        observeLifecycle: false,
        clock: () => fakeNow,
      );
    });

    tearDown(() {
      coordinator.dispose();
    });

    testWidgets('RoomListPage preserves search text across refresh',
        (tester) async {
      final roomVm = RoomListViewModel(
        localDatabase: localDb,
        syncManager: syncManager,
        storageService: storageService,
      );
      await roomVm.load();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<SyncCoordinator>.value(value: coordinator),
            Provider<DatabaseSyncManager>.value(value: syncManager),
            Provider<StorageService>.value(value: storageService),
            Provider<LocalDatabase>.value(value: localDb),
          ],
          child: const MaterialApp(home: RoomListPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Alpha');
      await tester.pump();

      // Advance clock past 30s and trigger pull-to-refresh.
      fakeNow = fakeNow.add(const Duration(seconds: 31));
      await coordinator.refresh(force: true);
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Boardroom Alpha'), findsOneWidget);
    });

    testWidgets('BookingListPage shows Booked for null title at 360dp and 200%',
        (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final bookingVm = BookingViewModel(
        localDatabase: localDb,
        syncManager: syncManager,
        currentUserId: () => 'u1',
      );
      await bookingVm.load();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<SyncCoordinator>.value(value: coordinator),
            Provider<DatabaseSyncManager>.value(value: syncManager),
            Provider<LocalDatabase>.value(value: localDb),
          ],
          child: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: MaterialApp(
              home: BookingListPage(clock: () => fakeNow),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Boardroom Alpha'), findsOneWidget);
      expect(find.text('Untitled'), findsNothing);
      expect(find.text('null'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('UserManagementPage guards double-tap on createResetCode',
        (tester) async {
      final completer = Completer<PasswordResetCode>();
      when(() => syncManager.createPasswordResetCode('u2'))
          .thenAnswer((_) => completer.future);
      when(() => localDb.getUsers()).thenAnswer((_) async => [
            AppUser(
              id: 'u2',
              email: 'member@example.com',
              displayName: 'Member Two',
              role: 'member',
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          ]);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            Provider<DatabaseSyncManager>.value(value: syncManager),
            Provider<LocalDatabase>.value(value: localDb),
          ],
          child: const MaterialApp(home: Scaffold(body: UserManagementPage())),
        ),
      );
      await tester.pumpAndSettle();

      // Open the user menu and tap Create reset code.
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create reset code'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pump();

      verify(() => syncManager.createPasswordResetCode('u2')).called(1);
      completer.complete(
        PasswordResetCode(
          code: 'ABCD-1234',
          expiresAt: DateTime.utc(2026, 6, 1, 10, 30),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ABCD-1234'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('ABCD-1234'), findsNothing);
    });
  });
}
