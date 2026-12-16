import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/routing/app_router.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/register_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

void main() {
  late FakeAuthRepository repo;
  late SharedPreferences prefs;
  late AuthViewModel authViewModel;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    repo = FakeAuthRepository(initialUser: null);
    authViewModel = AuthViewModel(repo, prefs)..init();
  });

  tearDown(() {
    authViewModel.dispose();
    repo.dispose();
  });

  group('RegisterPage', () {
    testWidgets('validation errors show on empty submit', (tester) async {
      await pumpWithProviders(
        tester,
        const RegisterPage(),
        authViewModel: authViewModel,
      );

      final submit = find.widgetWithText(ElevatedButton, 'Create Account');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pump();

      expect(find.text('Full name is required'), findsOneWidget);
      expect(find.text('Email is required'), findsOneWidget);
      expect(find.text('Employee ID is required'), findsOneWidget);
      expect(find.text('Department is required'), findsOneWidget);
      expect(
          find.text('Password must be at least 6 characters'), findsOneWidget);
    });

    testWidgets('admin switch is present (documents current behaviour)',
        (tester) async {
      await pumpWithProviders(
        tester,
        const RegisterPage(),
        authViewModel: authViewModel,
      );

      expect(find.text('Admin Account'), findsOneWidget);
      expect(find.byType(SwitchListTile), findsOneWidget);
    });

    testWidgets('submit calls repository with entered fields', (tester) async {
      final db = _MockLocalDatabase();
      when(() => db.getRooms()).thenAnswer((_) async => []);
      when(() => db.getBookings()).thenAnswer((_) async => []);
      final router = AppRouter(authViewModel).router;
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
            ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
            Provider<LocalDatabase>.value(value: db),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Navigate from Login to Register.
      expect(find.byType(LoginPage), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Create one'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterPage), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full name'),
        'Asha Example',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'asha@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Employee ID'),
        'EMP-1001',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Department'),
        'Engineering',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'secret123',
      );

      final submit = find.widgetWithText(ElevatedButton, 'Create Account');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(repo.lastRegisteredArgs, {
        'fullName': 'Asha Example',
        'email': 'asha@example.com',
        'employeeId': 'EMP-1001',
        'department': 'Engineering',
        'password': 'secret123',
        'role': 'member',
      });
      expect(find.text('Welcome, Asha Example'), findsOneWidget);
    });
  });
}
