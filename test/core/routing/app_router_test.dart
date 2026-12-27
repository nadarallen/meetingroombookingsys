import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/routing/app_router.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_analytics_page.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_dashboard_page.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/user_management_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/home/presentation/pages/home_page.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockDatabaseSyncManager extends Mock implements DatabaseSyncManager {
  _MockDatabaseSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
    when(() => appSettingsListenable)
        .thenReturn(ValueNotifier(AppSettings.defaults()));
    when(() => lastSuccessfulPullAt).thenReturn(DateTime.utc(2026, 6, 18));
  }
}

void main() {
  late FakeAuthRepository repo;
  late SharedPreferences prefs;
  late AuthViewModel authViewModel;
  late _MockLocalDatabase localDb;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    repo = FakeAuthRepository(emitInitial: false);
    authViewModel = AuthViewModel(repo, prefs)..init();
    localDb = _MockLocalDatabase();
    when(() => localDb.getRooms()).thenAnswer((_) async => []);
    when(() => localDb.getBookings()).thenAnswer((_) async => []);
    when(() => localDb.getUsers()).thenAnswer((_) async => []);
  });

  tearDown(() {
    authViewModel.dispose();
    repo.dispose();
  });

  group('AppRouter', () {
    testWidgets('unauthenticated user redirected to /auth/login',
        (tester) async {
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: localDb),
            Provider<DatabaseSyncManager>.value(
                value: _MockDatabaseSyncManager()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      repo.emitUser(null);
      await tester.pumpAndSettle();

      expect(find.byType(LoginPage), findsOneWidget);
    });

    testWidgets('authenticated user at /auth/login redirected home',
        (tester) async {
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: localDb),
            Provider<DatabaseSyncManager>.value(
                value: _MockDatabaseSyncManager()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      repo.emitUser(null);
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);

      repo.emitUser(aUser());
      await tester.pumpAndSettle();

      expect(find.byType(HomePage), findsOneWidget);
      expect(find.text('Hello, Asha'), findsOneWidget);
    });

    testWidgets('non-admin redirected from /admin and all /admin/* subroutes',
        (tester) async {
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: localDb),
            Provider<DatabaseSyncManager>.value(
                value: _MockDatabaseSyncManager()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      repo.emitUser(aUser(role: 'member'));
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);

      for (final path in [
        '/admin',
        '/admin/users',
        '/admin/analytics',
        '/admin/settings',
      ]) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(find.byType(HomePage), findsOneWidget);
        expect(find.byType(AdminDashboardPage), findsNothing);
        expect(find.byType(UserManagementPage), findsNothing);
        expect(find.byType(AdminAnalyticsPage), findsNothing);
      }
    });

    testWidgets('admin deep links open the matching dashboard tab',
        (tester) async {
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: localDb),
            Provider<DatabaseSyncManager>.value(
                value: _MockDatabaseSyncManager()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      repo.emitUser(aUser(role: 'admin'));
      await tester.pumpAndSettle();

      router.go('/admin');
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardPage), findsOneWidget);
      expect(find.text('Today by room'), findsOneWidget);

      router.go('/admin/users');
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardPage), findsOneWidget);
      expect(find.byType(UserManagementPage), findsOneWidget);

      router.go('/admin/analytics');
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardPage), findsOneWidget);
      expect(find.byType(AdminAnalyticsPage), findsOneWidget);

      router.go('/admin/settings');
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardPage), findsOneWidget);
      expect(find.text('Booking policy'), findsOneWidget);
    });

    testWidgets('live role demotion redirects admin out of /admin',
        (tester) async {
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: localDb),
            Provider<DatabaseSyncManager>.value(
                value: _MockDatabaseSyncManager()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      repo.emitUser(aUser(role: 'admin'));
      await tester.pumpAndSettle();

      router.go('/admin/settings');
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardPage), findsOneWidget);

      repo.emitUser(aUser(role: 'member'));
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(AdminDashboardPage), findsNothing);
    });

    for (final (path, expectedMarker) in [
      ('/admin', 'Today by room'),
      ('/admin/users', 'No users found'),
      ('/admin/analytics', 'Export CSV'),
      ('/admin/settings', 'Booking policy'),
    ]) {
      testWidgets('admin route "$path" opens its dashboard tab',
          (tester) async {
        final router = AppRouter(authViewModel).router;
        addTearDown(router.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(
                  create: (_) => ThemeNotifier(prefs)..load()),
              ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
              Provider<LocalDatabase>.value(value: localDb),
              Provider<DatabaseSyncManager>.value(
                  value: _MockDatabaseSyncManager()),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        repo.emitUser(aUser(role: 'admin'));
        await tester.pumpAndSettle();

        router.go(path);
        await tester.pumpAndSettle();

        expect(find.byType(AdminDashboardPage), findsOneWidget);
        expect(find.text(expectedMarker), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
