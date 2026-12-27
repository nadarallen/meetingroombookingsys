import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/network/remote_api.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_analytics_page.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_dashboard_page.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/broadcast_notification_page.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/user_management_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/screen.dart';
import '../../../helpers/test_helpers.dart';

/// Opens the action menu on [name]'s card. A snackbar from the previous step
/// would cover the lowest card, so it is dismissed first.
Future<void> openActionsFor(WidgetTester tester, String name) async {
  ScaffoldMessenger.of(tester.element(find.byType(UserManagementPage)))
      .clearSnackBars();
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.widgetWithText(ListTile, name),
      matching: find.byTooltip('User actions'),
    ),
  );
}

void main() {
  late LocalDatabase localDb;
  late FakeApi fakeApi;
  late RemoteApi remoteApi;
  late DatabaseSyncManager syncManager;
  late FakeAuthRepository authRepo;
  late AuthViewModel authVm;

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  // Called inside each test body, not from setUp: setUp runs outside the
  // fake-async zone, and streams or completed futures created there deliver
  // their callbacks on a queue the test never flushes.
  void createFixtures() {
    localDb = testWidgetLocalDatabase();
    fakeApi = FakeApi(currentUserId: 'admin-1', currentUserRole: 'admin');
    remoteApi = fakeApi.createRemoteApi();
    syncManager = DatabaseSyncManager(
      localDatabase: localDb,
      remoteApi: remoteApi,
      isAdmin: () => true,
    );
    authRepo = FakeAuthRepository(
      initialUser: aUser(uid: 'admin-1', role: 'admin'),
    );
    authVm = AuthViewModel(authRepo, prefs)..init();
  }

  tearDown(() async {
    authVm.dispose();
    authRepo.dispose();
    await syncManager.dispose();
    await localDb.close();
  });

  testWidgets(
      'overview hides Pending Approvals outside approval mode and shows it in approval mode',
      (tester) async {
    createFixtures();
    await localDb.upsertRoom(aRoom(id: 'room-1'));
    await localDb.upsertUser(anAppUser(id: 'admin-1', role: 'admin'));
    await localDb.upsertBooking(
      aBooking(
        id: 'b-p',
        userId: 'admin-1',
        status: BookingStatus.pending,
      ),
    );

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    expect(find.text('Pending Approvals'), findsNothing);

    await syncManager.updateAppSettings(
      const AppSettings(confirmationMode: ConfirmationMode.approval),
    );

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    expect(find.text('Pending Approvals'), findsOneWidget);
  });

  testWidgets(
      'overview quick actions open Analytics tab and Broadcast page with simulated label',
      (tester) async {
    createFixtures();
    await pumpWithProviders(
      tester,
      const AdminDashboardPage(),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('View Analytics'));
    await tester.tap(find.text('View Analytics'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminAnalyticsPage), findsOneWidget);

    await tester.tap(find.text('Overview'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Send Broadcast'));
    await tester.tap(find.text('Send Broadcast'));
    await tester.pumpAndSettle();

    expect(find.byType(BroadcastNotificationPage), findsOneWidget);
    expect(
      find.textContaining('Simulated: no notification is sent'),
      findsOneWidget,
    );
  });

  testWidgets(
      'users tab shows fullName, booking/no-show counts, role toggle writes role with confirm dialog, and guards self and last admin',
      (tester) async {
    createFixtures();
    fakeApi.users['admin-1'] = {
      'id': 'admin-1',
      'fullName': 'Admin Self',
      'email': 'admin@example.com',
      'employeeId': 'E-1',
      'department': 'IT',
      'role': 'admin',
      'isActive': true,
      'createdAt': '2026-06-01T00:00:00.000Z',
      'updatedAt': '2026-06-01T00:00:00.000Z',
    };
    fakeApi.users['member-1'] = {
      'id': 'member-1',
      'fullName': 'Asha Fullname',
      'email': 'asha@example.com',
      'employeeId': 'E-2',
      'department': 'Ops',
      'role': 'member',
      'isActive': true,
      'createdAt': '2026-06-01T00:00:00.000Z',
      'updatedAt': '2026-06-01T00:00:00.000Z',
    };
    await syncManager.syncFromCloud();
    await localDb.upsertRoom(aRoom(id: 'room-1'));
    await localDb.upsertBookings([
      aBooking(id: 'b-1', userId: 'member-1', status: BookingStatus.confirmed),
      aBooking(
        id: 'b-2',
        userId: 'member-1',
        status: BookingStatus.noShow,
        startTime: DateTime.utc(2026, 6, 16, 9, 0),
        endTime: DateTime.utc(2026, 6, 16, 10, 0),
      ),
    ]);

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(initialTab: AdminDashboardPage.usersTab),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    expect(find.text('Asha Fullname'), findsOneWidget);
    expect(find.text('Admin Self'), findsOneWidget);
    expect(find.text('Bookings: 2 • No-shows: 1'), findsOneWidget);
    expect(find.text('Make Admin'), findsNothing);

    // Try to demote self (also last admin): blocked with snackbar.
    await tester.tap(find.byTooltip('User actions').first);
    await tester.pumpAndSettle();
    expect(find.text('Make Admin'), findsNothing);
    await tester.tap(find.text('Demote to Member'));
    await tester.pumpAndSettle();
    expect(
      find.text('You cannot remove your own admin role.'),
      findsOneWidget,
    );

    // Promote Asha to admin via confirm dialog.
    await openActionsFor(tester, 'Asha Fullname');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote to Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Change User Role'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Confirm'));
    await tester.pumpAndSettle();

    final promotedDoc = fakeApi.users['member-1'];
    expect(promotedDoc?['role'], 'admin');
    expect(promotedDoc?.containsKey('isAdmin'), isFalse);

    // Demote Asha back to member while admin-1 remains admin.
    await openActionsFor(tester, 'Asha Fullname');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Demote to Member'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Confirm'));
    await tester.pumpAndSettle();

    final demotedDoc = fakeApi.users['member-1'];
    expect(demotedDoc?['role'], 'member');

    // Toggle Asha inactive -> writes isActive: false.
    await openActionsFor(tester, 'Asha Fullname');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deactivate'));
    await tester.pumpAndSettle();

    final deactivatedDoc = fakeApi.users['member-1'];
    expect(deactivatedDoc?['isActive'], isFalse);
  });

  testWidgets(
      'last-admin guard blocks demoting the only other admin when not self',
      (tester) async {
    createFixtures();
    fakeApi.users['only-admin'] = {
      'id': 'only-admin',
      'fullName': 'Sole Admin',
      'email': 'sole@example.com',
      'employeeId': 'E-3',
      'department': 'IT',
      'role': 'admin',
      'isActive': true,
      'createdAt': '2026-06-01T00:00:00.000Z',
      'updatedAt': '2026-06-01T00:00:00.000Z',
    };
    await syncManager.syncFromCloud();

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(initialTab: AdminDashboardPage.usersTab),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('User actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Demote to Member'));
    await tester.pumpAndSettle();

    expect(find.text('Cannot demote the last admin.'), findsOneWidget);
    expect(fakeApi.users['only-admin']?['role'], 'admin');
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('settings tab fits a small phone at text scale $scale',
        (tester) async {
      useSmallPhone(tester, textScale: scale);
      createFixtures();
      await pumpWithProviders(
        tester,
        const AdminDashboardPage(initialTab: AdminDashboardPage.settingsTab),
        authViewModel: authVm,
        localDatabase: localDb,
        remoteApi: remoteApi,
        syncManager: syncManager,
      );
      await tester.pumpAndSettle();

      expect(find.text('Booking policy'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final open = find.widgetWithText(TextFormField, 'Open hour (0-23)');
      final close = find.widgetWithText(TextFormField, 'Close hour (1-24)');
      expect(tester.getTopLeft(close).dy,
          greaterThan(tester.getBottomLeft(open).dy));
    });
  }

  testWidgets('settings tab loads and saves settings/app round trip',
      (tester) async {
    createFixtures();
    await remoteApi.updateSettings(
      const AppSettings(
        businessStartHour: 8,
        businessEndHour: 18,
        maxBookingMinutes: 120,
        bookingHorizonDays: 14,
        confirmationMode: ConfirmationMode.autoConfirmCheckIn,
        checkInWindowMinutes: 15,
        reminderMinutesBefore: 10,
      ),
    );

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(initialTab: AdminDashboardPage.settingsTab),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    expect(find.text('Slot size (minutes)'), findsNothing);
    expect(
      find.text('Counted in 15-minute slots. Applies to admins too.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Auto-confirm + check-in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Admin approval').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Max booking (min)'),
      '180',
    );
    await tester.ensureVisible(find.text('Save Settings'));
    await tester.tap(find.text('Save Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Settings saved.'), findsOneWidget);
    final saved = await remoteApi.fetchSettings();
    expect(saved.confirmationMode, ConfirmationMode.approval);
    expect(saved.maxBookingMinutes, 180);
  });

  testWidgets('settings tab validates max booking minutes between 15 and 1440',
      (tester) async {
    createFixtures();
    await pumpWithProviders(
      tester,
      const AdminDashboardPage(initialTab: AdminDashboardPage.settingsTab),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Max booking (min)'),
      '10',
    );
    await tester.ensureVisible(find.text('Save Settings'));
    await tester.tap(find.text('Save Settings'));
    await tester.pumpAndSettle();

    expect(
      find.text('Max booking minutes must be between 15 and 1440'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Max booking (min)'),
      '1441',
    );
    await tester.ensureVisible(find.text('Save Settings'));
    await tester.tap(find.text('Save Settings'));
    await tester.pumpAndSettle();

    expect(
      find.text('Max booking minutes must be between 15 and 1440'),
      findsOneWidget,
    );
  });

  testWidgets(
      'bookings tab filters, shows failed-sync rows, and approves pending bookings in approval mode',
      (tester) async {
    createFixtures();
    await syncManager.updateAppSettings(
      const AppSettings(confirmationMode: ConfirmationMode.approval),
    );
    await localDb.upsertRoom(aRoom(id: 'room-1', name: 'Boardroom Alpha'));
    await localDb.upsertUser(
      anAppUser(id: 'user-1', displayName: 'Asha Example'),
    );
    fakeApi.bookings['b-pending'] = {
      'id': 'b-pending',
      'roomId': 'room-1',
      'userId': 'user-1',
      'startTime': DateTime.utc(2026, 6, 15, 9, 0).toIso8601String(),
      'endTime': DateTime.utc(2026, 6, 15, 10, 0).toIso8601String(),
      'status': 'pending',
      'title': 'Pending Review',
      'notes': null,
      'checkedIn': false,
      'createdAt': '2026-06-01T00:00:00.000Z',
      'updatedAt': '2026-06-01T00:00:00.000Z',
    };
    await localDb.upsertBookings([
      aBooking(
        id: 'b-pending',
        title: 'Pending Review',
        status: BookingStatus.pending,
      ),
      aBooking(
        id: 'b-failed',
        title: 'Broken Sync',
        status: BookingStatus.pending,
        syncStatus: SyncStatus.failed,
        lastSyncError: 'conflict',
        startTime: DateTime.utc(2026, 6, 16, 9, 0),
        endTime: DateTime.utc(2026, 6, 16, 10, 0),
      ),
    ]);

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(initialTab: AdminDashboardPage.bookingsTab),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    expect(find.text('Pending Review'), findsOneWidget);
    expect(find.text('Broken Sync'), findsOneWidget);
    expect(find.text('Sync failed (conflict)'), findsOneWidget);

    // Only the unsent-but-healthy row can be approved, not the failed one.
    expect(find.text('Approve'), findsOneWidget);
    await tester.ensureVisible(find.text('Approve'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();

    final updated = await localDb.getBookingById('b-pending');
    expect(updated?.status, BookingStatus.confirmed);
  });

  testWidgets('bookings tab rejects a pending booking and cancels another',
      (tester) async {
    createFixtures();
    await syncManager.updateAppSettings(
      const AppSettings(confirmationMode: ConfirmationMode.approval),
    );
    fakeApi.bookings['b-reject'] = {
      'id': 'b-reject',
      'roomId': 'room-1',
      'userId': 'user-1',
      'startTime': DateTime.utc(2026, 6, 15, 9, 0).toIso8601String(),
      'endTime': DateTime.utc(2026, 6, 15, 10, 0).toIso8601String(),
      'status': 'pending',
      'title': 'Meeting',
      'notes': null,
      'checkedIn': false,
      'createdAt': '2026-06-01T00:00:00.000Z',
      'updatedAt': '2026-06-01T00:00:00.000Z',
    };
    fakeApi.bookings['b-cancel'] = {
      'id': 'b-cancel',
      'roomId': 'room-1',
      'userId': 'user-1',
      'startTime': DateTime.utc(2026, 6, 14, 9, 0).toIso8601String(),
      'endTime': DateTime.utc(2026, 6, 14, 10, 0).toIso8601String(),
      'status': 'confirmed',
      'title': 'Meeting',
      'notes': null,
      'checkedIn': false,
      'createdAt': '2026-06-01T00:00:00.000Z',
      'updatedAt': '2026-06-01T00:00:00.000Z',
    };
    await localDb.upsertBookings([
      aBooking(id: 'b-reject', status: BookingStatus.pending),
      aBooking(
        id: 'b-cancel',
        status: BookingStatus.confirmed,
        startTime: DateTime.utc(2026, 6, 14, 9, 0),
        endTime: DateTime.utc(2026, 6, 14, 10, 0),
      ),
    ]);

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(initialTab: AdminDashboardPage.bookingsTab),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Reject'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(
      (await localDb.getBookingById('b-reject'))?.status,
      BookingStatus.rejected,
    );

    ScaffoldMessenger.of(tester.element(find.byType(TabBarView)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Cancel Booking'));
    await tester.pumpAndSettle();
    expect(
      (await localDb.getBookingById('b-cancel'))?.status,
      BookingStatus.cancelled,
    );
  });

  testWidgets(
      'analytics tab computes utilization, no-show rate, and copies CSV',
      (tester) async {
    createFixtures();
    String? copiedCsv;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedCsv = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final recent = DateTime.now().subtract(const Duration(days: 1));
    await localDb.upsertRoom(aRoom(id: 'room-1', name: 'Boardroom Alpha'));
    await localDb.upsertUser(
      anAppUser(id: 'user-1', displayName: 'Asha Example'),
    );
    await localDb.upsertBookings([
      aBooking(
        id: 'b-ok',
        startTime: recent,
        endTime: recent.add(const Duration(hours: 2)),
        status: BookingStatus.completed,
      ),
      aBooking(
        id: 'b-ns',
        startTime: recent.add(const Duration(hours: 3)),
        endTime: recent.add(const Duration(hours: 4)),
        status: BookingStatus.noShow,
      ),
    ]);

    await pumpWithProviders(
      tester,
      const AdminDashboardPage(initialTab: AdminDashboardPage.analyticsTab),
      authViewModel: authVm,
      localDatabase: localDb,
      remoteApi: remoteApi,
      syncManager: syncManager,
    );
    await tester.pumpAndSettle();

    expect(find.text('Utilization'), findsOneWidget);
    expect(find.text('No-Show Rate'), findsOneWidget);
    expect(find.text('50.0%'), findsOneWidget);

    await tester.tap(find.text('Export CSV'));
    await tester.pumpAndSettle();

    expect(copiedCsv, isNotNull);
    expect(copiedCsv, contains('summary,no_show_rate_percent,50.0'));
    expect(copiedCsv, contains('room_utilization,Boardroom Alpha,'));
  });
}
