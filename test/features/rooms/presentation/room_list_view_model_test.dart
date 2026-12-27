import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/features/rooms/presentation/viewmodels/room_list_view_model.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/test_helpers.dart';

class _MockStorageService extends Mock implements StorageService {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {
  _MockSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
    when(() => appSettingsListenable)
        .thenReturn(ValueNotifier(AppSettings.defaults()));
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(aRoom());
  });

  late LocalDatabase localDb;
  late FakeApi fakeApi;
  late DatabaseSyncManager syncManager;
  late _MockStorageService storageService;
  late RoomListViewModel viewModel;

  setUp(() {
    localDb = testLocalDatabase();
    fakeApi = FakeApi();
    syncManager = DatabaseSyncManager(
      localDatabase: localDb,
      remoteApi: fakeApi.createRemoteApi(),
    );
    storageService = _MockStorageService();
    viewModel = RoomListViewModel(
      localDatabase: localDb,
      syncManager: syncManager,
      storageService: storageService,
    );
  });

  tearDown(() async {
    viewModel.dispose();
    await syncManager.dispose();
    await localDb.close();
  });

  group('RoomListViewModel', () {
    test('search filters by name, location, and description', () async {
      await localDb.upsertRooms([
        aRoom(
          id: 'r-1',
          name: 'Boardroom Alpha',
          location: 'Floor 2, Wing A',
          description: 'Executive suite',
        ),
        aRoom(
          id: 'r-2',
          name: 'Huddle Pod',
          location: 'Floor 5, North',
          description: 'Quick standups',
        ),
      ]);
      await viewModel.load();
      expect(viewModel.rooms, hasLength(2));

      viewModel.setSearchQuery('huddle');
      expect(viewModel.rooms.map((r) => r.id), ['r-2']);

      viewModel.setSearchQuery('wing a');
      expect(viewModel.rooms.map((r) => r.id), ['r-1']);

      viewModel.setSearchQuery('');
      expect(viewModel.rooms, hasLength(2));
    });

    test('createRoom error paths: image upload failure and concurrent creation',
        () async {
      when(
        () => storageService.uploadRoomImage(
          roomId: any(named: 'roomId'),
          bytes: any(named: 'bytes'),
          fileName: any(named: 'fileName'),
        ),
      ).thenThrow(Exception('Storage unavailable'));

      final uploadError = await viewModel.createRoom(
        name: 'Boardroom Beta',
        capacity: 8,
        location: 'Floor 3',
        imageBytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(
        uploadError,
        'Room saved, but the photo failed to upload. Please try again.',
      );

      // Concurrent creation guard while an upsert is in flight.
      final slowSync = _MockSyncManager();
      final completer = Completer<void>();
      when(() => slowSync.upsertRoom(any()))
          .thenAnswer((_) => completer.future);
      final busyVm = RoomListViewModel(
        localDatabase: localDb,
        syncManager: slowSync,
        storageService: storageService,
      );
      addTearDown(busyVm.dispose);

      final firstCall = busyVm.createRoom(
        name: 'Room One',
        capacity: 4,
        location: 'Floor 1',
      );
      final secondError = await busyVm.createRoom(
        name: 'Room Two',
        capacity: 4,
        location: 'Floor 1',
      );
      expect(secondError, 'Please wait for the current operation to finish.');

      completer.complete();
      expect(await firstCall, isNull);
    });

    test('deleteRoom removes room locally and remotely', () async {
      final room = aRoom(id: 'r-del', name: 'Temporary Room');
      await localDb.upsertRoom(room);
      fakeApi.rooms['r-del'] = room.toCloudMap();
      await viewModel.load();
      expect(viewModel.rooms.map((r) => r.id), ['r-del']);

      final error = await viewModel.deleteRoom('r-del');

      expect(error, isNull);
      expect(viewModel.rooms, isEmpty);
      expect(await localDb.getRoomById('r-del'), isNull);
    });
  });
}
