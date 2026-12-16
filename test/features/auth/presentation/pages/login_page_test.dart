import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/routing/app_router.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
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

  group('LoginPage', () {
    testWidgets('empty submit shows both validation errors', (tester) async {
      await pumpWithProviders(
        tester,
        const LoginPage(),
        authViewModel: authViewModel,
      );

      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pump();

      expect(find.text('Email is required'), findsOneWidget);
      expect(
          find.text('Password must be at least 6 characters'), findsOneWidget);
    });

    testWidgets('invalid email error shows on submit', (tester) async {
      await pumpWithProviders(
        tester,
        const LoginPage(),
        authViewModel: authViewModel,
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'not-an-email',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'secret123',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pump();

      expect(find.text('Enter a valid email address'), findsOneWidget);
    });

    testWidgets('successful login navigates home', (tester) async {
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

      expect(find.byType(LoginPage), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'asha@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'secret123',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pumpAndSettle();

      expect(find.text('Welcome, Asha Example'), findsOneWidget);
      expect(find.byType(LoginPage), findsNothing);
    });

    testWidgets('forgot password prompts when email is empty', (tester) async {
      await pumpWithProviders(
        tester,
        const LoginPage(),
        authViewModel: authViewModel,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Forgot password?'));
      await tester.pump();

      expect(find.text('Please enter your email first.'), findsOneWidget);
      expect(repo.lastResetEmail, isNull);
    });

    testWidgets('forgot password sends reset email when email is provided',
        (tester) async {
      await pumpWithProviders(
        tester,
        const LoginPage(),
        authViewModel: authViewModel,
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'asha@example.com',
      );
      await tester.tap(find.widgetWithText(TextButton, 'Forgot password?'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(repo.lastResetEmail, 'asha@example.com');
      expect(find.text('Password reset email sent.'), findsOneWidget);
    });
  });
}
