import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/core/theme/app_theme.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/home/presentation/pages/home_page.dart';
import 'package:meeting_room_booking/shared/widgets/app_shell.dart';
import 'package:meeting_room_booking/shared/widgets/sync_status_bar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

void main() {
  late _MockLocalDatabase db;
  late AuthViewModel auth;
  late ThemeNotifier themeNotifier;

  Future<void> initDeps() async {
    db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => <Room>[]);
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => <Booking>[]);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    auth = AuthViewModel(repo, prefs);
    await auth.init();
    themeNotifier = ThemeNotifier(prefs);
    await themeNotifier.load();
  }

  Widget wrap(Widget child, {ThemeMode mode = ThemeMode.light}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        ChangeNotifierProvider<ThemeNotifier>.value(value: themeNotifier),
        Provider<LocalDatabase>.value(value: db),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        home: child,
      ),
    );
  }

  testWidgets('shows busy, closed, and no rooms states', (tester) async {
    await initDeps();

    // No rooms
    await tester.pumpWidget(
      wrap(HomePage(
        key: const ValueKey('busy'),
        clock: () => siteTime(2026, 12, 27, 10, 0),
      )),
    );
    await tester.pumpAndSettle();
    expect(find.text('No rooms available.'), findsOneWidget);

    // Closed (before 8:00)
    when(() => db.getRooms()).thenAnswer(
      (_) async => [aRoom(id: 'r1', name: 'Boardroom Alpha')],
    );
    await tester.pumpWidget(
      wrap(HomePage(
        key: const ValueKey('closed'),
        clock: () => siteTime(2026, 12, 27, 7, 0),
      )),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Closed. Opens at'), findsOneWidget);

    // Busy all day
    when(() => db.getBookings(roomId: any(named: 'roomId'))).thenAnswer(
      (_) async => [
        aBooking(
          id: 'b1',
          roomId: 'r1',
          userId: 'other-user',
          startTime: siteTime(2026, 12, 27, 8, 0),
          endTime: siteTime(2026, 12, 27, 20, 0),
          status: BookingStatus.confirmed,
        ),
      ],
    );
    await tester.pumpWidget(
      wrap(HomePage(
        key: const ValueKey('busy'),
        clock: () => siteTime(2026, 12, 27, 10, 0),
      )),
    );
    await tester.pumpAndSettle();
    expect(find.text('No rooms free for the rest of the day.'), findsOneWidget);
  });

  testWidgets('SyncStatusBar shows offline and waiting states', (tester) async {
    await initDeps();

    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: SyncStatusBar(
            isOffline: true,
            lastSuccessAt: siteTime(2026, 12, 27, 14, 10),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
        find.textContaining('Offline. Showing bookings from'), findsOneWidget);

    var retried = false;
    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: SyncStatusBar(
            isOffline: false,
            pendingCount: 1,
            onRetry: () => retried = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 booking is waiting to be sent.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);
  });

  testWidgets('360 dp at 200% text with 60-char room name and dark mode',
      (tester) async {
    await initDeps();
    final longName = 'A' * 60;
    when(() => db.getRooms()).thenAnswer(
      (_) async => [aRoom(id: 'r1', name: longName)],
    );

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await tester.pumpWidget(
      wrap(
        HomePage(clock: () => siteTime(2026, 12, 27, 10, 0)),
        mode: ThemeMode.dark,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(longName), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
  });

  testWidgets('AppShell uses NavigationRail at 700 dp width', (tester) async {
    await initDeps();
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      wrap(const AppShell(location: '/', child: SizedBox.shrink())),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('disposes minute timer cleanly', (tester) async {
    await initDeps();
    await tester.pumpWidget(
      wrap(HomePage(
        key: const ValueKey('busy'),
        clock: () => siteTime(2026, 12, 27, 10, 0),
      )),
    );
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('last Book button clears FAB when scrolled to end at 200% text',
      (tester) async {
    await initDeps();
    when(() => db.getRooms()).thenAnswer(
      (_) async => [
        aRoom(id: 'r1', name: 'Boardroom'),
        aRoom(id: 'r2', name: 'Focus Room'),
        aRoom(id: 'r3', name: 'Huddle'),
      ],
    );

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await tester.pumpWidget(
      wrap(HomePage(clock: () => siteTime(2026, 12, 27, 10, 0))),
    );
    await tester.pumpAndSettle();

    // Scroll all the way to the bottom so the bottom padding is exercised.
    await tester.drag(find.byType(ListView), const Offset(0, -1000));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1000));
    await tester.pumpAndSettle();

    final lastBook = find.text('Book').last;
    final bookRect = tester.getRect(lastBook);
    final fabRect = tester.getRect(find.byType(FloatingActionButton));
    expect(bookRect.overlaps(fabRect), isFalse);
  });
}
