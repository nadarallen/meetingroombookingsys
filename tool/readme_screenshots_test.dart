// Test helper in tool/ that exercises internal state for README screenshots.
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/theme/app_theme.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/admin_dashboard_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/booking_list_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/pages/new_booking_page.dart';
import 'package:meeting_room_booking/features/bookings/presentation/viewmodels/booking_view_model.dart';
import 'package:meeting_room_booking/features/home/presentation/pages/home_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_detail_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_list_page.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/helpers/test_database.dart';
import '../test/helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {
  _MockSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
    when(() => appSettingsListenable)
        .thenReturn(ValueNotifier<AppSettings>(AppSettings.defaults()));
    when(() => lastSuccessfulPullAt).thenReturn(_fixedNow);
  }
}

class _MockStorage extends Mock implements StorageService {}

final DateTime _fixedNow = DateTime.utc(2026, 6, 15, 3, 30);

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot == null || flutterRoot.isEmpty) {
    throw StateError('FLUTTER_ROOT environment variable is not set.');
  }
  final fontsDir = '$flutterRoot/bin/cache/artifacts/material_fonts';

  final robotoLoader = FontLoader('Roboto');
  for (final file in [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]) {
    final bytes = await File('$fontsDir/$file').readAsBytes();
    robotoLoader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await robotoLoader.load();

  final iconLoader = FontLoader('MaterialIcons');
  final iconBytes =
      await File('$fontsDir/MaterialIcons-Regular.otf').readAsBytes();
  iconLoader.addFont(Future.value(ByteData.sublistView(iconBytes)));
  await iconLoader.load();
}

void _usePhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1720); // 400x860 logical @ 2x
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  // _capture turns this back on; the test framework checks it before teardown.
  debugDisableShadows = false;
}

void _useLargeTextPhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(720, 1520); // 360x760 logical @ 2x
  tester.view.devicePixelRatio = 2.0;
  tester.platformDispatcher.textScaleFactorTestValue = 2.0;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  debugDisableShadows = false;
}

void _useTabletSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(2048, 1536); // 1024x768 logical @ 2x
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  debugDisableShadows = false;
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename, {
  String? expectText = 'Boardroom',
}) async {
  expect(tester.takeException(), isNull);
  expect(find.textContaining('Failed to fetch'), findsNothing);
  expect(find.textContaining('Could not load'), findsNothing);
  expect(find.byType(CircularProgressIndicator), findsNothing);
  if (expectText != null) {
    expect(find.textContaining(expectText), findsWidgets);
  }
  await tester.runAsync(() async {
    final boundary = boundaryKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final dir = Directory('docs/media');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    await File('${dir.path}/$filename').writeAsBytes(
      byteData!.buffer.asUint8List(),
    );
  });
  debugDisableShadows = true;
}

List<dynamic> _sampleRooms() => [
      aRoom(
        id: 'room-1',
        name: 'Boardroom',
        capacity: 12,
        location: 'Floor 2, Wing A',
        description: 'Executive presentation room with 4K display',
      ),
      aRoom(
        id: 'room-2',
        name: 'Huddle',
        capacity: 4,
        location: 'Floor 2, Wing B',
        description: 'Quick syncs and pair programming',
      ),
      aRoom(
        id: 'room-3',
        name: 'Focus Room',
        capacity: 2,
        location: 'Floor 3, Quiet Zone',
        description: 'Soundproof booth for calls',
      ),
      aRoom(
        id: 'room-4',
        name: 'Training Room',
        capacity: 24,
        location: 'Floor 1, Atrium',
        description: 'Workshop space with dual projectors',
      ),
    ];

List<Booking> _sampleBookings() => [
      aBooking(
        id: 'booking-1',
        roomId: 'room-1',
        userId: 'user-1',
        title: 'Q3 Architecture Review',
        startTime: DateTime.utc(2026, 6, 15, 3, 30),
        endTime: DateTime.utc(2026, 6, 15, 4, 30),
        status: BookingStatus.confirmed,
        checkedIn: false,
      ),
      aBooking(
        id: 'booking-2',
        roomId: 'room-1',
        userId: 'user-2',
        title: 'Sprint Planning',
        startTime: DateTime.utc(2026, 6, 15, 7, 30),
        endTime: DateTime.utc(2026, 6, 15, 9, 0),
        status: BookingStatus.confirmed,
        checkedIn: false,
      ),
      aBooking(
        id: 'booking-3',
        roomId: 'room-2',
        userId: 'user-2',
        title: 'Design Critique',
        startTime: DateTime.utc(2026, 6, 15, 5, 0),
        endTime: DateTime.utc(2026, 6, 15, 6, 0),
        status: BookingStatus.confirmed,
        checkedIn: false,
      ),
      aBooking(
        id: 'booking-4',
        roomId: 'room-3',
        userId: 'user-1',
        title: '1:1 Sync',
        startTime: DateTime.utc(2026, 6, 15, 9, 30),
        endTime: DateTime.utc(2026, 6, 15, 10, 30),
        status: BookingStatus.confirmed,
        checkedIn: false,
        syncStatus: SyncStatus.pendingUp,
      ),
    ];

Future<LocalDatabase> _seededDb(
  WidgetTester tester, {
  List<Booking>? bookings,
}) async {
  final db = testWidgetLocalDatabase();
  addTearDown(db.close);
  await db.upsertRooms(_sampleRooms().cast());
  await db.upsertBookings(bookings ?? _sampleBookings());
  await db.upsertUsers([
    anAppUser(id: 'user-1', displayName: 'Asha Example', isAdmin: true),
    anAppUser(
      id: 'user-2',
      email: 'liam@example.com',
      displayName: 'Liam Example',
    ),
  ]);
  return db;
}

void main() {
  setUpAll(() async {
    await _loadFonts();
    registerFallbackValue(aBooking());
  });

  testWidgets('login.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: null);
    final auth = AuthViewModel(repo, prefs)..init();
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: const LoginPage(),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'login.png', expectText: null);
  });

  testWidgets('home.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: HomePage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'home.png');
  });

  testWidgets('home-tablet.png', (tester) async {
    _useTabletSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: HomePage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'home-tablet.png');
  });

  testWidgets('home-dark.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomePage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'home-dark.png');
  });

  testWidgets('home-large-text.png', (tester) async {
    _useLargeTextPhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: HomePage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();
    // Scrolled a little, so that the round button covers no other button.
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, -70),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'home-large-text.png');
  });

  testWidgets('rooms.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: RoomListPage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();
    // Wait for the embedded RoomDetailPage's async database read to complete.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connect to see this day'), findsNothing);
    expect(find.textContaining('Busy'), findsOneWidget);
    await _capture(tester, key, 'rooms.png');
  });

  testWidgets('room.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: RoomDetailPage(
            roomId: 'room-1',
            clock: () => _fixedNow,
          ),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    expect(find.text('Connect to see this day'), findsNothing);
    expect(find.textContaining('Q3 Architecture Review'), findsOneWidget);
    await _capture(tester, key, 'room.png');
  });

  testWidgets('room-tablet.png', (tester) async {
    _useTabletSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: RoomListPage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();
    // Select Boardroom so its schedule (with Q3 Architecture Review) is shown.
    await tester.tap(find.text('Boardroom'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connect to see this day'), findsNothing);
    expect(find.textContaining('Q3 Architecture Review'), findsOneWidget);
    await _capture(tester, key, 'room-tablet.png');
  });

  testWidgets('booking-form.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = _MockLocalDatabase();
    final sync = _MockSyncManager();
    when(() => db.getRooms()).thenAnswer((_) async => _sampleRooms().cast());
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => []);
    when(() => db.hasBookingConflict(any(),
            excludeBookingId: any(named: 'excludeBookingId')))
        .thenAnswer((_) async => false);
    final vm = BookingViewModel(
      syncManager: sync,
      localDatabase: db,
      currentUserId: () => 'user-1',
    );
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);
    addTearDown(vm.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: NewBookingPage(
            initialRoomId: 'room-1',
            clock: () => _fixedNow,
          ),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: sync,
      extraProviders: [
        ChangeNotifierProvider<BookingViewModel>.value(value: vm),
      ],
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title (optional)'),
      'Q3 Architecture Review',
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'booking-form.png');
  });

  testWidgets('my-bookings.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => _sampleRooms().cast());
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => _sampleBookings());
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: BookingListPage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    expect(find.text('Check in'), findsOneWidget);
    await _capture(tester, key, 'my-bookings.png');
  });

  testWidgets('empty-bookings.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => _sampleRooms().cast());
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => const []);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: BookingListPage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'empty-bookings.png', expectText: null);
  });

  testWidgets('my-bookings-dark.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser());
    final auth = AuthViewModel(repo, prefs)..init();
    final db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => _sampleRooms().cast());
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => _sampleBookings());
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.dark,
          home: BookingListPage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    expect(find.text('Check in'), findsOneWidget);
    await _capture(tester, key, 'my-bookings-dark.png');
  });

  testWidgets('admin-dashboard.png', (tester) async {
    _usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = FakeAuthRepository(initialUser: aUser(role: 'admin'));
    final auth = AuthViewModel(repo, prefs)..init();
    final db = await _seededDb(tester);
    addTearDown(repo.dispose);
    addTearDown(auth.dispose);

    final key = GlobalKey();
    await pumpWithProviders(
      tester,
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: AdminDashboardPage(clock: () => _fixedNow),
        ),
      ),
      authViewModel: auth,
      themeNotifier: ThemeNotifier(prefs)..load(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      wrapWithMaterialApp: false,
    );
    await tester.pumpAndSettle();

    await _capture(tester, key, 'admin-dashboard.png', expectText: null);
  });
}
