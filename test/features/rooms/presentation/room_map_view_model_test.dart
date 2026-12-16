import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/features/rooms/presentation/viewmodels/room_map_view_model.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/test_helpers.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {}

void main() {
  late _MockLocalDatabase localDb;
  late _MockSyncManager syncManager;
  late RoomMapViewModel viewModel;

  setUp(() {
    localDb = _MockLocalDatabase();
    syncManager = _MockSyncManager();
    viewModel = RoomMapViewModel(
      localDatabase: localDb,
      syncManager: syncManager,
    );
  });

  tearDown(() {
    viewModel.dispose();
  });

  group('RoomMapViewModel', () {
    test('load populates rooms, bookings, and roomsWithCoordinates', () async {
      when(() => localDb.getRooms()).thenAnswer(
        (_) async => [
          aRoom(id: 'r-gps', latitude: 14.6, longitude: 120.98),
          aRoom(id: 'r-nogps', latitude: null, longitude: null),
        ],
      );
      when(() => localDb.getBookings()).thenAnswer((_) async => [aBooking()]);

      await viewModel.load();

      expect(viewModel.loading, isFalse);
      expect(viewModel.error, isNull);
      expect(viewModel.rooms, hasLength(2));
      expect(viewModel.bookings, hasLength(1));
      expect(viewModel.roomsWithCoordinates.map((r) => r.id), ['r-gps']);
      verifyNever(() => syncManager.syncFromCloud());
    });

    test('load with refreshRemote syncs from cloud first', () async {
      when(() => syncManager.syncFromCloud()).thenAnswer((_) async {});
      when(() => localDb.getRooms()).thenAnswer((_) async => []);
      when(() => localDb.getBookings()).thenAnswer((_) async => []);

      await viewModel.load(refreshRemote: true);

      verify(() => syncManager.syncFromCloud()).called(1);
    });

    test('load failure sets error message', () async {
      when(() => localDb.getRooms()).thenThrow(Exception('db error'));

      await viewModel.load();

      expect(viewModel.loading, isFalse);
      expect(viewModel.error, 'Unable to load rooms for map view.');
    });
  });
}
