import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/routing/app_router.dart';
import 'package:meeting_room_booking/core/theme/app_theme.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/new_booking_page.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/screen.dart';
import '../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {
  _MockSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
    when(() => appSettingsListenable)
        .thenReturn(ValueNotifier(AppSettings.defaults()));
    when(() => lastSuccessfulPullAt).thenReturn(DateTime.utc(2026, 6, 18));
  }
}

class _MockStorage extends Mock implements StorageService {}

void main() {
  Future<void> pump(WidgetTester tester, {String role = 'member'}) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser(role: role));
    final auth = AuthViewModel(repo, prefs)..init();
    final db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => [aRoom()]);
    when(() => db.getAmenities()).thenAnswer((_) async => const []);
    when(() => db.getRoomById('room-1')).thenAnswer((_) async => aRoom());
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => []);
    final router = AppRouter(auth).router;
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
          ChangeNotifierProvider<AuthViewModel>.value(value: auth),
          Provider<LocalDatabase>.value(value: db),
          Provider<DatabaseSyncManager>.value(value: _MockSyncManager()),
          Provider<StorageService>.value(value: _MockStorage()),
        ],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder destination(String label) =>
      find.widgetWithText(NavigationDestination, label);

  testWidgets('members get three destinations and no admin entry',
      (tester) async {
    useSmallPhone(tester);
    await pump(tester);

    expect(find.byType(PageView), findsNothing);
    expect(find.text('New booking'), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(3));
    expect(destination('Admin'), findsNothing);
    expect(find.text('Admin panel'), findsNothing);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
  });

  testWidgets('destinations switch screens, each with a way back',
      (tester) async {
    useSmallPhone(tester);
    await pump(tester);

    await tester.tap(destination('Rooms'));
    await tester.pumpAndSettle();
    expect(find.text('Meeting Rooms'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(destination('My bookings'));
    await tester.pumpAndSettle();
    expect(find.text('No bookings yet.'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(destination('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Hello, Asha'), findsOneWidget);
  });

  testWidgets('the booking form covers the bottom navigation', (tester) async {
    useSmallPhone(tester);
    await pump(tester);

    await tester.tap(find.text('New booking'));
    await tester.pumpAndSettle();

    expect(find.byType(NewBookingPage), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('Book on a room opens the form for that room', (tester) async {
    useSmallPhone(tester);
    await pump(tester);
    await tester.tap(destination('Rooms'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Boardroom Alpha'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ChoiceChip).at(1));
    await tester.pumpAndSettle();

    final freeSlot = find.textContaining('Free,').first;
    await tester.ensureVisible(freeSlot);
    await tester.tap(freeSlot);
    await tester.pumpAndSettle();

    final page = tester.widget<NewBookingPage>(find.byType(NewBookingPage));
    expect(page.initialRoomId, 'room-1');
  });

  testWidgets('admins get a fourth destination; 200% text does not overflow',
      (tester) async {
    useSmallPhone(tester, textScale: 2);
    await pump(tester, role: 'admin');

    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(destination('Admin'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
