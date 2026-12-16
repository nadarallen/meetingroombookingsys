import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/routing/app_router.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_dashboard_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/home/presentation/pages/home_page.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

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
      expect(find.text('Welcome, Asha Example'), findsOneWidget);
    });

    testWidgets('non-admin redirected from /admin', (tester) async {
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: localDb),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      repo.emitUser(aUser(role: 'member'));
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);

      router.go('/admin');
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(AdminDashboardPage), findsNothing);

      router.go('/admin/users');
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(AdminDashboardPage), findsNothing);
    });

    testWidgets('admin can open /admin', (tester) async {
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: localDb),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      repo.emitUser(aUser(role: 'admin'));
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);

      router.go('/admin');
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardPage), findsOneWidget);
      expect(find.text('Admin Dashboard'), findsOneWidget);
    });
  });
}
