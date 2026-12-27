import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/amenity.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/core/network/api_client.dart';
import 'package:meeting_room_booking/core/network/remote_api.dart';
import 'package:meeting_room_booking/features/rooms/presentation/viewmodels/room_list_view_model.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';

import '../helpers/fake_api.dart';
import '../helpers/test_database.dart';

void main() {
  late LocalDatabase db;
  late FakeApi fakeApi;
  late RemoteApi remoteApi;

  setUp(() async {
    db = await testLocalDatabase();
    fakeApi = FakeApi(currentUserRole: 'admin');
    remoteApi = fakeApi.createRemoteApi();
  });

  tearDown(() async {
    await db.close();
  });

  test('A: upsertAmenity, upsertRoom, updateSettings send only schema fields',
      () async {
    final amenity = await remoteApi.upsertAmenity(
      Amenity(
        id: 'am-1',
        name: 'Projector',
        description: '4K',
        icon: 'tv',
        metadata: {'extra': true},
      ),
    );
    expect(amenity.name, 'Projector');

    final room = await remoteApi.upsertRoom(
      Room(
        id: 'room-1',
        name: 'Alpha',
        capacity: 10,
        location: 'Floor 1',
        amenityIds: const ['am-1'],
        isActive: false,
      ),
    );
    expect(room.id, 'room-1');

    final settings = await remoteApi.updateSettings(
      const AppSettings(
        businessStartHour: 9,
        businessEndHour: 18,
        maxBookingMinutes: 120,
        bookingHorizonDays: 14,
        confirmationMode: ConfirmationMode.approval,
        checkInWindowMinutes: 10,
        reminderMinutesBefore: 5,
        siteUtcOffsetMinutes: 330,
      ),
    );
    expect(settings.businessStartHour, 9);

    // FakeApi rejects unknown fields on writes with 400 invalid_request.
    final rawClient = ApiClient(
      baseUrl: 'https://example.test',
      httpClient: fakeApi.createClient(),
      sessionStore: MemorySessionStore(),
    );
    await expectLater(
      () => rawClient.put('/amenities/am-2', body: {
        'name': 'Bad',
        'metadata': {'a': 1},
      }),
      throwsA(
        isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 400)
            .having((e) => e.code, 'code', 'invalid_request'),
      ),
    );
  });

  test('B: queued delete survives pull when delete fails with 503', () async {
    final now = DateTime.utc(2026, 5, 10, 10, 0);
    fakeApi.bookings['b-1'] = {
      'id': 'b-1',
      'roomId': 'room-1',
      'userId': 'user-1',
      'startTime': now.toIso8601String(),
      'endTime': now.add(const Duration(hours: 1)).toIso8601String(),
      'status': 'confirmed',
      'title': 'Standup',
      'notes': null,
      'checkedIn': false,
      'createdAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
    };

    var failDelete = true;
    fakeApi.onRequest = (req) {
      if (req.method == 'DELETE' && req.url.path == '/v1/bookings/b-1') {
        if (failDelete) {
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'unavailable',
                'message': 'Try later',
                'requestId': 'req-1',
              },
            }),
            503,
            headers: {'content-type': 'application/json'},
          );
        }
      }
      return null;
    };

    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: remoteApi,
      isAdmin: () => false,
      clock: () => now,
    );

    await sync.syncFromCloud();
    expect((await db.getBookings()).map((b) => b.id), ['b-1']);

    await sync.deleteBooking('b-1');
    expect(await db.getBookings(), isEmpty);

    // Pull while delete is still pending_delete: must not resurrect b-1.
    await sync.syncFromCloud();
    expect(await db.getBookings(), isEmpty);
    final allRows = await db.getAllBookingsForSync();
    expect(allRows.length, 1);
    expect(allRows.first.syncStatus, SyncStatus.pendingDelete);

    // Next push succeeds and deletes it on the server.
    failDelete = false;
    await sync.pushPendingChanges();
    expect(fakeApi.bookings.containsKey('b-1'), isFalse);
    expect(await db.getAllBookingsForSync(), isEmpty);
  });

  test('C: updateRoom preserves amenityIds and isActive and can clear fields',
      () async {
    final original = Room(
      id: 'room-c',
      name: 'Beta',
      capacity: 6,
      location: 'Floor 2',
      description: 'Has whiteboard',
      imageUrl: 'https://cdn.example.test/pic.png',
      amenityIds: const ['am-1', 'am-2'],
      latitude: 12.9,
      longitude: 77.6,
      isActive: false,
    );
    await db.upsertRoom(original);
    await remoteApi.upsertRoom(original);

    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: remoteApi,
      isAdmin: () => true,
    );
    final storage = StorageService(
      apiClient: ApiClient(
        baseUrl: 'https://example.test',
        httpClient: fakeApi.createClient(),
        sessionStore: MemorySessionStore(),
      ),
    );
    final vm = RoomListViewModel(
      localDatabase: db,
      syncManager: sync,
      storageService: storage,
    );

    final err = await vm.updateRoom(
      roomId: 'room-c',
      name: 'Beta Updated',
      capacity: 8,
      location: 'Floor 2',
      description: null,
      imageUrl: null,
      latitude: null,
      longitude: null,
    );
    expect(err, isNull);

    final updated = await db.getRoomById('room-c');
    expect(updated, isNotNull);
    expect(updated!.name, 'Beta Updated');
    expect(updated.amenityIds, ['am-1', 'am-2']);
    expect(updated.isActive, isFalse);
    expect(updated.description, isNull);
    expect(updated.imageUrl, isNull);
    expect(updated.latitude, isNull);
    expect(updated.longitude, isNull);
  });

  test('D: upsertRoom strips own host from imageUrl and upload skips 2nd PUT',
      () async {
    var putRoomCount = 0;
    String? lastPutImageUrl;
    final client = ApiClient(
      baseUrl: 'http://localhost:3000',
      httpClient: MockClient((req) async {
        if (req.method == 'PUT' && req.url.path == '/v1/rooms/room-d') {
          putRoomCount++;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          lastPutImageUrl = body['imageUrl'] as String?;
          return http.Response(
            jsonEncode({
              ...body,
              'id': 'room-d',
              'updatedAt': '2026-05-10T00:00:00.000Z'
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.method == 'PUT' && req.url.path == '/v1/rooms/room-d/image') {
          return http.Response(
            jsonEncode({'imageUrl': '/v1/images/abc-123'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.method == 'GET' && req.url.path == '/v1/rooms') {
          return http.Response(
            jsonEncode({'items': [], 'nextCursor': null}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('', 404);
      }),
      sessionStore: MemorySessionStore(),
    );

    final api = RemoteApi(client);
    final saved = await api.upsertRoom(
      Room(
        id: 'room-d',
        name: 'Delta',
        capacity: 4,
        location: 'F1',
        imageUrl: 'http://localhost:3000/v1/images/abc-123',
      ),
    );
    expect(lastPutImageUrl, '/v1/images/abc-123');
    expect(saved.imageUrl, 'http://localhost:3000/v1/images/abc-123');
    expect(putRoomCount, 1);

    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: api,
      isAdmin: () => true,
    );
    final vm = RoomListViewModel(
      localDatabase: db,
      syncManager: sync,
      storageService: StorageService(apiClient: client),
    );
    final png =
        Uint8List.fromList(img.encodePng(img.Image(width: 2, height: 2)));
    final err = await vm.createRoom(
      roomId: 'room-d',
      name: 'Delta',
      capacity: 4,
      location: 'F1',
      imageBytes: png,
      imageFileName: 'photo.png',
    );
    expect(err, isNull);
    // Only 1 PUT /rooms/room-d (before image upload), not a second one after.
    expect(putRoomCount, 2);
  });

  test(
      'E: createRoom retry reuses roomId and StorageService sniffs magic bytes',
      () async {
    String? seenContentType;
    var failUpload = true;
    final client = ApiClient(
      baseUrl: 'https://example.test',
      httpClient: MockClient((req) async {
        if (req.method == 'PUT' &&
            req.url.path.startsWith('/v1/rooms/') &&
            !req.url.path.endsWith('/image')) {
          final id = req.url.path.split('/').last;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(
                {...body, 'id': id, 'updatedAt': '2026-05-10T00:00:00.000Z'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.method == 'PUT' && req.url.path.endsWith('/image')) {
          seenContentType = req.headers['content-type'];
          if (failUpload) {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'unavailable',
                  'message': 'Upload failed',
                  'requestId': 'r1',
                },
              }),
              503,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({'imageUrl': '/v1/images/img-1'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('', 404);
      }),
      sessionStore: MemorySessionStore(),
    );

    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: RemoteApi(client),
      isAdmin: () => true,
    );
    final vm = RoomListViewModel(
      localDatabase: db,
      syncManager: sync,
      storageService: StorageService(apiClient: client),
    );

    final png =
        Uint8List.fromList(img.encodePng(img.Image(width: 2, height: 2)));
    final firstErr = await vm.createRoom(
      name: 'Echo',
      capacity: 5,
      location: 'F1',
      imageBytes: png,
      // Wrong extension: must still be detected as image/png from magic bytes.
      imageFileName: 'wrong_name.jpg',
    );
    expect(firstErr, contains('photo failed to upload'));
    expect(seenContentType, 'image/png');
    final savedId = vm.lastCreatedRoomId;
    expect(savedId, isNotNull);

    failUpload = false;
    final secondErr = await vm.createRoom(
      roomId: savedId,
      name: 'Echo',
      capacity: 5,
      location: 'F1',
      imageBytes: png,
      imageFileName: 'wrong_name.jpg',
    );
    expect(secondErr, isNull);
    final rooms = await db.getRooms();
    expect(rooms.length, 1);
    expect(rooms.first.id, savedId);
  });
}
