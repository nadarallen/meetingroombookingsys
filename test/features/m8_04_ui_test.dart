import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_dashboard_page.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';
import 'package:meeting_room_booking/features/auth/domain/errors/auth_failure.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/profile_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/chat/presentation/pages/chat_page.dart';
import 'package:meeting_room_booking/features/splash/splash_page.dart';
import 'package:meeting_room_booking/shared/services/ai/ai_chat_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_auth_repository.dart';
import '../helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('LoginPage toggles password visibility at 360dp 200% dark mode',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final prefs = await SharedPreferences.getInstance();
    final auth = AuthViewModel(FakeAuthRepository(), prefs);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: auth,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: const LoginPage(),
        ),
      ),
    );

    expect(find.text('Meeting Room Booking'), findsOneWidget);
    expect(find.byTooltip('Show password'), findsOneWidget);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(find.byTooltip('Hide password'), findsOneWidget);
  });

  testWidgets('SplashPage shows Try again after 10 seconds', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository();
    final auth = AuthViewModel(repo, prefs);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: auth,
        child: const MaterialApp(home: SplashPage()),
      ),
    );

    expect(find.text('Meeting Room Booking'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);

    await tester.pump(const Duration(seconds: 11));
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('ProfilePage change password with wrong current password',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository()
      ..changePasswordError = const AuthFailure('Current password is wrong.');
    final auth = AuthViewModel(repo, prefs);
    repo.emitUser(
      UserProfile(
        uid: 'u1',
        email: 'asha@example.com',
        fullName: 'Asha Example',
        employeeId: 'E1',
        department: 'Eng',
        role: 'member',
      ),
    );
    await auth.init();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
        ],
        child: const MaterialApp(home: ProfilePage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Asha Example'), findsOneWidget);
    await tester.ensureVisible(find.text('Change password'));
    await tester.tap(find.text('Change password'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Current password'), 'wrong pass');
    await tester.enterText(find.widgetWithText(TextFormField, 'New password'),
        'correct horse battery');
    await tester.tap(find.widgetWithText(FilledButton, 'Update'));
    await tester.pumpAndSettle();

    expect(find.text('Current password is wrong.'), findsOneWidget);
  });

  testWidgets('ProfilePage warns on sign out when pending bookings exist',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final db = testWidgetLocalDatabase();
    addTearDown(db.close);
    await db.upsertBooking(
      Booking(
        id: 'b1',
        roomId: 'r1',
        userId: 'u1',
        title: 'Sync me',
        startTime: DateTime(2026, 12, 27, 10),
        endTime: DateTime(2026, 12, 27, 11),
        syncStatus: SyncStatus.pendingUp,
      ),
    );

    final repo = FakeAuthRepository();
    final auth = AuthViewModel(repo, prefs);
    repo.emitUser(
      UserProfile(
        uid: 'u1',
        email: 'asha@example.com',
        fullName: 'Asha Example',
        employeeId: 'E1',
        department: 'Eng',
        role: 'member',
      ),
    );
    await auth.init();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          Provider<LocalDatabase>.value(value: db),
        ],
        child: const MaterialApp(home: ProfilePage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Sign out'));
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    expect(find.text('Unsent bookings'), findsOneWidget);
  });

  testWidgets('ChatPage shows honest message when no key is configured',
      (tester) async {
    final db = testWidgetLocalDatabase();
    addTearDown(db.close);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<LocalDatabase>.value(value: db),
          Provider<AiChatService>(create: (_) => AiChatService()),
        ],
        child: const MaterialApp(home: ChatPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('The assistant is not configured in this build.'),
      findsOneWidget,
    );
  });

  testWidgets('AdminDashboardPage uses NavigationRail at 840dp width',
      (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final prefs = await SharedPreferences.getInstance();
    final db = testWidgetLocalDatabase();
    addTearDown(db.close);
    final repo = FakeAuthRepository();
    final auth = AuthViewModel(repo, prefs);
    repo.emitUser(
      UserProfile(
        uid: 'admin1',
        email: 'admin@example.com',
        fullName: 'Admin Example',
        employeeId: 'A1',
        department: 'Ops',
        role: 'admin',
      ),
    );
    await auth.init();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          Provider<LocalDatabase>.value(value: db),
        ],
        child: const MaterialApp(home: AdminDashboardPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
  });
}
