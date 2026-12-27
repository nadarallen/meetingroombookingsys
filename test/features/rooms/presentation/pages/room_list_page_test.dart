import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_detail_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_list_page.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../../../../helpers/screen.dart';
import '../../../../helpers/test_helpers.dart';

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
  Future<void> pump(WidgetTester tester, List<Room> rooms) async {
    final db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => rooms);
    when(() => db.getAmenities()).thenAnswer((_) async => const []);
    when(() => db.getBookings()).thenAnswer((_) async => const <Booking>[]);
    when(() => db.getRoomById(any())).thenAnswer((inv) async =>
        rooms.where((r) => r.id == inv.positionalArguments[0]).firstOrNull);
    when(() => db.getBookings(roomId: any(named: 'roomId')))
        .thenAnswer((_) async => const <Booking>[]);
    await pumpWithProviders(
      tester,
      const RoomListPage(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
    );
    await tester.pumpAndSettle();
  }

  testWidgets('compact row shows capacity and location', (tester) async {
    useSmallPhone(tester);
    await pump(tester, [aRoom(capacity: 1)]);

    expect(find.text('Available'), findsNothing);
    expect(find.textContaining('1 people · '), findsOneWidget);
    expect(find.text('Boardroom Alpha'), findsOneWidget);
  });

  testWidgets('two panes at 1000 dp shows list and RoomDetailPage side by side',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pump(tester, [aRoom(capacity: 6)]);
    expect(find.byType(RoomDetailPage), findsOneWidget);
    expect(find.text('Schedule'), findsOneWidget);
  });

  testWidgets('long names at 200% text do not overflow', (tester) async {
    useSmallPhone(tester, textScale: 2);
    await pump(tester, [
      aRoom(
        name: 'The Extraordinarily Long Named Executive Boardroom',
        location: 'North Campus, Building Seventeen, Fifth Floor, East Wing',
      ),
    ]);

    expect(tester.takeException(), isNull);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets('members get an empty state without admin advice',
      (tester) async {
    await pump(tester, []);

    expect(find.text('No rooms available'), findsOneWidget);
    expect(find.text('Add some rooms to get started'), findsNothing);
  });

  testWidgets('an empty search can be cleared', (tester) async {
    await pump(tester, [aRoom()]);
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No rooms match'), findsOneWidget);

    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Boardroom Alpha'), findsOneWidget);
  });

  testWidgets('login fits a short screen with 200% text', (tester) async {
    useSmallPhone(tester, textScale: 2, height: 480);
    await pumpWithProviders(tester, const LoginPage());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
