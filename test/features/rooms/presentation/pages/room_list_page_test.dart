import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/login_page.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_list_page.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../../../../helpers/screen.dart';
import '../../../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {}

class _MockStorage extends Mock implements StorageService {}

void main() {
  Future<void> pump(WidgetTester tester, List<Room> rooms) async {
    final db = _MockLocalDatabase();
    when(() => db.getRooms()).thenAnswer((_) async => rooms);
    await pumpWithProviders(
      tester,
      const RoomListPage(),
      localDatabase: db,
      syncManager: _MockSyncManager(),
      extraProviders: [Provider<StorageService>.value(value: _MockStorage())],
    );
    await tester.pumpAndSettle();
  }

  testWidgets('details offer Book room and Directions', (tester) async {
    useSmallPhone(tester);
    await pump(tester, [aRoom(capacity: 1)]);

    expect(find.text('Available'), findsNothing);
    expect(find.text('1 person'), findsOneWidget);
    await tester.tap(find.text('Boardroom Alpha'));
    await tester.pumpAndSettle();

    expect(find.text('Book room'), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      find.descendant(
          of: find.byType(BottomSheet), matching: find.text('Directions')),
      findsOneWidget,
    );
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
    expect(find.text('No rooms match your search'), findsOneWidget);

    await tester.tap(find.text('Clear'));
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
