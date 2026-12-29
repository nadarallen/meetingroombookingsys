import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/home/presentation/pages/home_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_detail_page.dart';
import 'package:meeting_room_booking/shared/widgets/app_loading.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _MockAuthViewModel extends Mock implements AuthViewModel {}

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {}

Future<void> _pumpPage(
  WidgetTester tester,
  Widget child, {
  required LocalDatabase db,
  required AuthViewModel auth,
  required DatabaseSyncManager sync,
}) async {
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<LocalDatabase>.value(value: db),
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
        Provider<DatabaseSyncManager>.value(value: sync),
      ],
      child: MaterialApp(home: child),
    ),
  );
}

void main() {
  late _MockLocalDatabase db;
  late _MockAuthViewModel auth;
  late _MockSyncManager sync;

  setUpAll(() {
    registerFallbackValue(AuthOperation.values.first);
  });

  setUp(() {
    db = _MockLocalDatabase();
    auth = _MockAuthViewModel();
    sync = _MockSyncManager();
    when(() => auth.isAdmin).thenReturn(false);
    when(() => auth.isAuthenticated).thenReturn(true);
    when(() => auth.user).thenReturn(null);
    when(() => auth.isBusy(any())).thenReturn(false);
    when(() => auth.errorMessage).thenReturn(null);
    when(() => auth.rememberMe).thenReturn(false);
    when(() => sync.appSettings).thenReturn(AppSettings.defaults());
    when(() => sync.appSettingsListenable)
        .thenReturn(ValueNotifier(AppSettings.defaults()));
    when(() => sync.lastSuccessfulPullAt).thenReturn(DateTime.utc(2026, 6, 15));
    when(() => db.getAmenities()).thenAnswer((_) async => const []);
    when(() => db.getBookings(
          roomId: any(named: 'roomId'),
          userId: any(named: 'userId'),
        )).thenAnswer((_) async => const []);
  });

  testWidgets('point 1: home shortcuts and login remember-me align at 400 px',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    when(() => db.getRooms()).thenAnswer(
      (_) async => [
        Room(id: 'r1', name: 'Boardroom', capacity: 10, location: 'Floor 1'),
      ],
    );

    await _pumpPage(
      tester,
      HomePage(clock: () => DateTime.utc(2026, 6, 15, 10, 0)),
      db: db,
      auth: auth,
      sync: sync,
    );
    await tester.pumpAndSettle();

    final headingRect = tester.getRect(find.text('Free now'));
    final iconRect =
        tester.getRect(find.byIcon(Icons.meeting_room_outlined).first);
    expect(iconRect.left, closeTo(headingRect.left, 0.5));

    await _pumpPage(
      tester,
      const LoginPage(),
      db: db,
      auth: auth,
      sync: sync,
    );
    await tester.pumpAndSettle();

    final emailRect =
        tester.getRect(find.widgetWithText(TextFormField, 'Email'));
    final checkboxRect = tester.getRect(find.byType(Checkbox));
    expect(checkboxRect.left, closeTo(emailRect.left, 4.0));
  });

  testWidgets('point 2: home has 48 px between columns at 1024 px',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    when(() => db.getRooms()).thenAnswer(
      (_) async => [
        Room(id: 'r1', name: 'Boardroom', capacity: 10, location: 'Floor 1'),
      ],
    );

    await _pumpPage(
      tester,
      HomePage(clock: () => DateTime.utc(2026, 6, 15, 10, 0)),
      db: db,
      auth: auth,
      sync: sync,
    );
    await tester.pumpAndSettle();

    final nextBookingRect = tester.getRect(find.text('Next booking'));
    final freeNowRect = tester.getRect(find.text('Free now'));
    final rowRect = tester.getRect(find.byType(Row).first);
    final expectedColumnWidth = (rowRect.width - 48) / 2;
    expect(
      freeNowRect.left - nextBookingRect.left,
      closeTo(expectedColumnWidth + 48, 1.0),
    );
  });

  testWidgets(
      'point 5: room detail page shows Room in app bar and name once as heading',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final room = Room(
      id: 'r1',
      name: 'Boardroom',
      capacity: 10,
      location: 'Floor 1',
    );
    when(() => db.getRoomById('r1')).thenAnswer((_) async => room);

    await _pumpPage(
      tester,
      RoomDetailPage(
        roomId: 'r1',
        clock: () => DateTime.utc(2026, 6, 15, 10, 0),
      ),
      db: db,
      auth: auth,
      sync: sync,
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AppBar, 'Room'), findsOneWidget);
    expect(find.text('Boardroom'), findsOneWidget);
  });

  testWidgets(
      'point 8: home scrolls last Book button clear of FAB at 2.0 scale',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    when(() => db.getRooms()).thenAnswer(
      (_) async => [
        for (var i = 1; i <= 3; i++)
          Room(id: 'r$i', name: 'Room $i', capacity: 6, location: 'Floor $i'),
      ],
    );

    await _pumpPage(
      tester,
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: HomePage(clock: () => DateTime.utc(2026, 6, 15, 10, 0)),
      ),
      db: db,
      auth: auth,
      sync: sync,
    );
    await tester.pumpAndSettle();

    final listFinder = find.byType(ListView).first;
    await tester.drag(listFinder, const Offset(0, -1000));
    await tester.pumpAndSettle();

    final fabRect = tester.getRect(find.byType(FloatingActionButton));
    final lastBook = find.text('Book').last;
    await tester.ensureVisible(lastBook);
    await tester.pumpAndSettle();
    final bookRect = tester.getRect(lastBook);
    expect(bookRect.bottom, lessThanOrEqualTo(fabRect.top));
  });

  testWidgets('point 9: AppLoading does not overflow at 200 px height',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            width: 400,
            child: AppLoading(message: 'Loading rooms...'),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
