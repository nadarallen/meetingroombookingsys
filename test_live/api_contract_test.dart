import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:meeting_room_booking/core/database/booking_exceptions.dart';
import 'package:meeting_room_booking/core/database/booking_validator.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/models/amenity.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/core/network/api_client.dart';
import 'package:meeting_room_booking/core/network/remote_api.dart';
import 'package:meeting_room_booking/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:meeting_room_booking/features/auth/domain/errors/auth_failure.dart';
import 'package:meeting_room_booking/features/rooms/presentation/viewmodels/room_list_view_model.dart';
import 'package:meeting_room_booking/shared/services/storage_service.dart';

import '../test/helpers/fake_api.dart' show MemorySessionStore;
import '../test/helpers/test_database.dart';

class _SwitchableHttpClient extends http.BaseClient {
  _SwitchableHttpClient(this._inner);

  final http.Client _inner;
  bool offline = false;
  bool throwAfterSend = false;
  int refreshCalls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/auth/refresh')) {
      refreshCalls++;
    }
    if (offline) {
      throw const SocketException('Simulated offline');
    }
    final response = await _inner.send(request);
    if (throwAfterSend) {
      throw const SocketException('Simulated lost response');
    }
    return response;
  }
}

void main() {
  final baseUrl = Platform.environment['MRBS_LIVE_URL'] ?? '';
  if (baseUrl.isEmpty) {
    test('MRBS_LIVE_URL must be set', () {
      fail('MRBS_LIVE_URL environment variable is required for live tests.');
    });
    return;
  }

  const adminEmail = 'admin@example.test';
  const password = 'correct horse battery';
  final runId = DateTime.now().millisecondsSinceEpoch;
  final runHex = (runId & 0xffffffff).toRadixString(16).padLeft(8, '0');

  DateTime nextWeekdaySlot(int dayOffset, int siteHour) {
    // Site is UTC+05:30; pick a weekday in business hours (09:00-17:00 site).
    var d = DateTime.now().toUtc().add(Duration(days: 1 + dayOffset));
    while (d.weekday == DateTime.saturday || d.weekday == DateTime.sunday) {
      d = d.add(const Duration(days: 1));
    }
    // siteHour in UTC+05:30 => UTC = siteHour - 5h30m
    return DateTime.utc(d.year, d.month, d.day, siteHour)
        .subtract(const Duration(hours: 5, minutes: 30));
  }

  Future<
      ({
        ApiClient client,
        AuthRepositoryImpl auth,
        RemoteApi api,
        MemorySessionStore store
      })> makeStack({http.Client? httpClient}) async {
    final store = MemorySessionStore();
    final client = ApiClient(
      baseUrl: baseUrl,
      httpClient: httpClient ?? http.Client(),
      sessionStore: store,
    );
    final auth = AuthRepositoryImpl(client, store);
    final api = RemoteApi(client);
    return (client: client, auth: auth, api: api, store: store);
  }

  test('1. register, logout, login, me, and profile update', () async {
    final stack = await makeStack();
    final email = 'member1_$runId@example.test';
    final reg = await stack.auth.register(
      email: email,
      password: password,
      fullName: 'Asha Example',
      employeeId: 'EMP-$runId-1',
      department: 'Engineering',
    );
    expect(reg.email, email);
    expect(reg.isAdmin, isFalse);

    await stack.auth.logout();
    expect(stack.store.accessToken, isNull);

    await stack.auth.login(email, password);
    final loggedIn = stack.store.lastUser!;
    expect(loggedIn.email, email);

    await stack.auth.refreshUser();
    expect(stack.store.lastUser?.fullName, 'Asha Example');

    final updated = await stack.auth.updateProfile(
      loggedIn.copyWith(
        fullName: 'Asha Updated',
        employeeId: 'EMP-$runId-1B',
        department: 'Product',
      ),
    );
    expect(updated.fullName, 'Asha Updated');
    expect(updated.department, 'Product');
  });

  test('2. expired access token refreshes once across concurrent calls',
      () async {
    final switchable = _SwitchableHttpClient(http.Client());
    final stack = await makeStack(httpClient: switchable);
    await stack.auth.login(adminEmail, password);

    await stack.store.saveSession(
      accessToken: 'expired.token.value',
      refreshToken: stack.store.refreshToken!,
      accessTokenExpiresAt:
          DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
      user: stack.store.lastUser!,
    );

    switchable.refreshCalls = 0;
    final results = await Future.wait([
      stack.api.fetchSettings(),
      stack.api.fetchRooms(),
    ]);
    expect(results.length, 2);
    expect(switchable.refreshCalls, 1);
  });

  test('3. wrong password gives app error message', () async {
    final stack = await makeStack();
    await expectLater(
      () => stack.auth.login(adminEmail, 'wrong password here'),
      throwsA(
        isA<AuthFailure>().having(
          (e) => e.message,
          'message',
          'Invalid email or password',
        ),
      ),
    );
  });

  test('4. amenity create, update, list, delete', () async {
    final stack = await makeStack();
    await stack.auth.login(adminEmail, password);

    final id = 'am_${runId}_4';
    final created = await stack.api.upsertAmenity(
      Amenity(
          id: id, name: 'Whiteboard', description: 'Dry erase', icon: 'edit'),
    );
    expect(created.name, 'Whiteboard');

    final updated = await stack.api.upsertAmenity(
      Amenity(id: id, name: 'Smartboard', description: '4K', icon: 'tv'),
    );
    expect(updated.name, 'Smartboard');

    final list = await stack.api.fetchAmenities();
    expect(list.any((a) => a.id == id && a.name == 'Smartboard'), isTrue);

    await stack.api.deleteAmenity(id);
    final afterDelete = await stack.api.fetchAmenities();
    expect(afterDelete.any((a) => a.id == id), isFalse);
  });

  test(
      '5. room create with amenities and position, edit via RoomListViewModel, delete',
      () async {
    final stack = await makeStack();
    await stack.auth.login(adminEmail, password);
    final db = testLocalDatabase();
    addTearDown(db.close);

    final amId = 'am_${runId}_5';
    await stack.api.upsertAmenity(Amenity(id: amId, name: 'Projector'));

    final roomId = 'rm_${runId}_5';
    final created = await stack.api.upsertRoom(
      Room(
        id: roomId,
        name: 'Room Five',
        capacity: 10,
        location: 'Floor 1',
        amenityIds: [amId],
        latitude: 12.9716,
        longitude: 77.5946,
      ),
    );
    await db.upsertRoom(created);

    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: stack.api,
      isAdmin: () => true,
    );
    final vm = RoomListViewModel(
      localDatabase: db,
      syncManager: sync,
      storageService: StorageService(apiClient: stack.client),
    );

    final err = await vm.updateRoom(
      roomId: roomId,
      name: 'Room Five Edited',
      capacity: 12,
      location: 'Floor 1',
    );
    expect(err, isNull);

    final remoteRooms = await stack.api.fetchRooms();
    final edited = remoteRooms.firstWhere((r) => r.id == roomId);
    expect(edited.name, 'Room Five Edited');
    expect(edited.amenityIds, [amId]);

    final inactiveId = 'rm_${runId}_5_inactive';
    final inactiveRoom = await stack.api.upsertRoom(
      Room(
        id: inactiveId,
        name: 'Inactive Room',
        capacity: 6,
        location: 'Floor 2',
        isActive: false,
      ),
    );
    await db.upsertRoom(inactiveRoom);
    final err2 = await vm.updateRoom(
      roomId: inactiveId,
      name: 'Inactive Room Edited',
      capacity: 8,
      location: 'Floor 2',
    );
    expect(err2, isNull);
    final editedInactive =
        (await stack.api.fetchRooms()).firstWhere((r) => r.id == inactiveId);
    expect(editedInactive.name, 'Inactive Room Edited');
    expect(editedInactive.isActive, isFalse);

    await stack.api.deleteRoom(inactiveId);
    await stack.api.deleteRoom(roomId);
    await stack.api.deleteAmenity(amId);
  });

  test('6. room photo upload, download, and edit preserves photo', () async {
    final stack = await makeStack();
    await stack.auth.login(adminEmail, password);
    final db = testLocalDatabase();
    addTearDown(db.close);

    final roomId = 'rm_${runId}_6';
    final created = await stack.api.upsertRoom(
      Room(id: roomId, name: 'Photo Room', capacity: 6, location: 'Floor 2'),
    );
    await db.upsertRoom(created);

    final storage = StorageService(apiClient: stack.client);
    final png =
        Uint8List.fromList(img.encodePng(img.Image(width: 4, height: 4)));
    final imageUrl = await storage.uploadRoomImage(
      roomId: roomId,
      bytes: png,
      fileName: 'room.png',
    );
    final resolved = stack.api.resolveImageUrl(imageUrl)!;
    final downloaded = await http.get(Uri.parse(resolved));
    expect(downloaded.statusCode, 200);
    expect(downloaded.bodyBytes.length, greaterThan(0));

    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: stack.api,
      isAdmin: () => true,
    );
    final vm = RoomListViewModel(
      localDatabase: db,
      syncManager: sync,
      storageService: storage,
    );
    await db.upsertRoom(created.copyWith(imageUrl: resolved));
    final err = await vm.updateRoom(
      roomId: roomId,
      name: 'Photo Room 2',
      capacity: 6,
      location: 'Floor 2',
      imageUrl: resolved,
    );
    expect(err, isNull);

    final rawRooms = await stack.client.get('/rooms?limit=100');
    final items = rawRooms?['items'] as List<dynamic>? ?? const [];
    final rawRoom = items.cast<Map<String, dynamic>>().firstWhere(
          (r) => r['id'] == roomId,
        );
    expect(rawRoom['imageUrl'], startsWith('/v1/images/'));

    final remote =
        (await stack.api.fetchRooms()).firstWhere((r) => r.id == roomId);
    expect(remote.imageUrl, isNotNull);
    final redownloaded = await http.get(Uri.parse(remote.imageUrl!));
    expect(redownloaded.statusCode, 200);
    expect(redownloaded.bodyBytes.length, greaterThan(0));
    await stack.api.deleteRoom(roomId);
  });

  test('7. settings read, update, read again, restore', () async {
    final stack = await makeStack();
    await stack.auth.login(adminEmail, password);

    final original = await stack.api.fetchSettings();
    final modified = original.copyWith(
      reminderMinutesBefore: original.reminderMinutesBefore == 15 ? 20 : 15,
    );
    await stack.api.updateSettings(modified);
    final reread = await stack.api.fetchSettings();
    expect(reread.reminderMinutesBefore, modified.reminderMinutesBefore);

    await stack.api.updateSettings(original);
  });

  test('8. booking online through sync manager', () async {
    final stack = await makeStack();
    await stack.auth.login(adminEmail, password);
    final user = stack.store.lastUser!;
    final db = testLocalDatabase();
    addTearDown(db.close);

    final roomId = 'rm_${runId}_8';
    await stack.api.upsertRoom(
      Room(id: roomId, name: 'Room 8', capacity: 4, location: 'F1'),
    );
    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: stack.api,
      isAdmin: () => true,
    );

    final start = nextWeekdaySlot(1, 10);
    final booking = Booking(
      id: '$runHex-0000-4000-8000-000000000008',
      roomId: roomId,
      userId: user.uid,
      startTime: start,
      endTime: start.add(const Duration(hours: 1)),
      title: 'Online Sync',
    );
    await sync.createBooking(booking);
    final remote = await stack.api.fetchBooking(booking.id);
    expect(remote.title, 'Online Sync');
    final localRows = await db.getAllBookingsForSync();
    expect(localRows, hasLength(1));
    final local = localRows.single;
    expect(local.syncStatus, SyncStatus.synced);
    expect(local.pendingOp, isNull);
    expect(local.status, remote.status);
    expect(local.startTime.toUtc(), remote.startTime.toUtc());
    expect(local.endTime.toUtc(), remote.endTime.toUtc());
    await stack.api.deleteRoom(roomId);
  });

  test('9. offline booking pushed once and idempotent on second push',
      () async {
    final switchable = _SwitchableHttpClient(http.Client());
    final stack = await makeStack(httpClient: switchable);
    await stack.auth.login(adminEmail, password);
    final user = stack.store.lastUser!;
    final db = testLocalDatabase();
    addTearDown(db.close);

    final roomId = 'rm_${runId}_9';
    await stack.api.upsertRoom(
      Room(id: roomId, name: 'Room 9', capacity: 4, location: 'F1'),
    );
    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: stack.api,
      isAdmin: () => true,
    );

    switchable.offline = true;
    final start = nextWeekdaySlot(2, 11);
    final booking = Booking(
      id: '$runHex-0000-4000-8000-000000000009',
      roomId: roomId,
      userId: user.uid,
      startTime: start,
      endTime: start.add(const Duration(hours: 1)),
      title: 'Offline Booking',
    );
    await sync.createBooking(booking);

    switchable.offline = false;
    await sync.pushPendingChanges();
    await sync.pushPendingChanges();

    final remote = await stack.api.fetchBookings(
      from: start.subtract(const Duration(hours: 1)),
      to: start.add(const Duration(hours: 2)),
      roomId: roomId,
    );
    expect(remote.length, 1);
    await stack.api.deleteRoom(roomId);
  });

  test('10. lost response on create recovers on next sync', () async {
    final switchable = _SwitchableHttpClient(http.Client());
    final stack = await makeStack(httpClient: switchable);
    await stack.auth.login(adminEmail, password);
    final user = stack.store.lastUser!;
    final db = testLocalDatabase();
    addTearDown(db.close);

    final roomId = 'rm_${runId}_10';
    await stack.api.upsertRoom(
      Room(id: roomId, name: 'Room 10', capacity: 4, location: 'F1'),
    );
    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: stack.api,
      isAdmin: () => true,
    );

    switchable.throwAfterSend = true;
    final start = nextWeekdaySlot(3, 12);
    final booking = Booking(
      id: '$runHex-0000-4000-8000-000000000010',
      roomId: roomId,
      userId: user.uid,
      startTime: start,
      endTime: start.add(const Duration(hours: 1)),
      title: 'Lost Response',
    );
    await sync.createBooking(booking);

    switchable.throwAfterSend = false;
    await sync.pushPendingChanges();
    final local = await db.getBookings(roomId: roomId);
    expect(local.length, 1);
    expect(local.first.syncStatus, SyncStatus.synced);
    await stack.api.deleteRoom(roomId);
  });

  test('11. two members book same hour: second gets BookingConflictException',
      () async {
    final stack1 = await makeStack();
    final u1 = await stack1.auth.register(
      email: 'm11a_$runId@example.test',
      password: password,
      fullName: 'Member A',
      employeeId: 'EMP-$runId-11A',
      department: 'Eng',
    );
    final switchable2 = _SwitchableHttpClient(http.Client());
    final stack2 = await makeStack(httpClient: switchable2);
    final u2 = await stack2.auth.register(
      email: 'm11b_$runId@example.test',
      password: password,
      fullName: 'Member B',
      employeeId: 'EMP-$runId-11B',
      department: 'Eng',
    );

    final adminStack = await makeStack();
    await adminStack.auth.login(adminEmail, password);
    final roomId = 'rm_${runId}_11';
    await adminStack.api.upsertRoom(
      Room(id: roomId, name: 'Room 11', capacity: 4, location: 'F1'),
    );

    final start = nextWeekdaySlot(4, 13);
    await stack1.api.putBooking(
      Booking(
        id: '$runHex-0000-4000-8000-00000000011a',
        roomId: roomId,
        userId: u1.uid,
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
        title: 'First',
      ),
    );

    await expectLater(
      () => stack2.api.putBooking(
        Booking(
          id: '$runHex-0000-4000-8000-00000000011b',
          roomId: roomId,
          userId: u2.uid,
          startTime: start,
          endTime: start.add(const Duration(hours: 1)),
          title: 'Second',
        ),
      ),
      throwsA(isA<BookingConflictException>()),
    );

    final db2 = testLocalDatabase();
    addTearDown(db2.close);
    final sync2 = DatabaseSyncManager(
      localDatabase: db2,
      remoteApi: stack2.api,
      isAdmin: () => false,
    );
    switchable2.offline = true;
    await sync2.createBooking(
      Booking(
        id: '$runHex-0000-4000-8000-00000000011c',
        roomId: roomId,
        userId: u2.uid,
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
        title: 'Second Offline',
      ),
    );
    switchable2.offline = false;
    await sync2.pushPendingChanges();
    final failedRows = await db2.getAllBookingsForSync();
    expect(failedRows, hasLength(1));
    expect(failedRows.single.syncStatus, SyncStatus.failed);

    final firstOnServer =
        await stack1.api.fetchBooking('$runHex-0000-4000-8000-00000000011a');
    expect(firstOnServer.title, 'First');
    expect(firstOnServer.userId, u1.uid);

    await adminStack.api.deleteRoom(roomId);
  });

  test('12. offline cancel, delete, and double edit', () async {
    final switchable = _SwitchableHttpClient(http.Client());
    final stack = await makeStack(httpClient: switchable);
    await stack.auth.login(adminEmail, password);
    final user = stack.store.lastUser!;
    final db = testLocalDatabase();
    addTearDown(db.close);

    final roomId = 'rm_${runId}_12';
    await stack.api.upsertRoom(
      Room(id: roomId, name: 'Room 12', capacity: 4, location: 'F1'),
    );
    final sync = DatabaseSyncManager(
      localDatabase: db,
      remoteApi: stack.api,
      isAdmin: () => true,
    );

    final start = nextWeekdaySlot(5, 14);
    final b1 = Booking(
      id: '$runHex-0000-4000-8000-00000000012a',
      roomId: roomId,
      userId: user.uid,
      startTime: start,
      endTime: start.add(const Duration(hours: 1)),
      title: 'To Edit',
    );
    await sync.createBooking(b1);

    switchable.offline = true;
    await sync.updateBooking(b1.copyWith(title: 'Edit 1'));
    await sync.updateBooking(b1.copyWith(title: 'Edit 2'));
    switchable.offline = false;
    await sync.pushPendingChanges();
    expect((await stack.api.fetchBooking(b1.id)).title, 'Edit 2');

    switchable.offline = true;
    await sync.updateBookingStatus(b1.id, BookingStatus.cancelled);
    switchable.offline = false;
    await sync.pushPendingChanges();
    expect(
      (await stack.api.fetchBooking(b1.id)).status,
      BookingStatus.cancelled,
    );

    final b2 = Booking(
      id: '$runHex-0000-4000-8000-00000000012b',
      roomId: roomId,
      userId: user.uid,
      startTime: start.add(const Duration(hours: 2)),
      endTime: start.add(const Duration(hours: 3)),
      title: 'To Delete',
    );
    await sync.createBooking(b2);

    switchable.offline = true;
    await sync.deleteBooking(b2.id);
    await sync.pushPendingChanges();

    switchable.offline = false;
    await sync.syncFromCloud();
    final visibleAfterPull = await db.getBookings();
    expect(visibleAfterPull.any((b) => b.id == b2.id), isFalse);

    await sync.pushPendingChanges();
    final allLocalAfterPush = await db.getAllBookingsForSync();
    expect(allLocalAfterPush.any((b) => b.id == b2.id), isFalse);
    await expectLater(
      () => stack.api.fetchBooking(b2.id),
      throwsA(isA<ApiException>()),
    );

    await stack.api.deleteRoom(roomId);
  });

  test('13. member sees other member booking without title/notes', () async {
    final adminStack = await makeStack();
    await adminStack.auth.login(adminEmail, password);
    final roomId = 'rm_${runId}_13';
    await adminStack.api.upsertRoom(
      Room(id: roomId, name: 'Room 13', capacity: 4, location: 'F1'),
    );

    final m1 = await makeStack();
    final u1 = await m1.auth.register(
      email: 'm13a_$runId@example.test',
      password: password,
      fullName: 'Member 13A',
      employeeId: 'EMP-$runId-13A',
      department: 'Eng',
    );
    final m2 = await makeStack();
    await m2.auth.register(
      email: 'm13b_$runId@example.test',
      password: password,
      fullName: 'Member 13B',
      employeeId: 'EMP-$runId-13B',
      department: 'Eng',
    );

    final start = nextWeekdaySlot(6, 15);
    final b = await m1.api.putBooking(
      Booking(
        id: '$runHex-0000-4000-8000-000000000013',
        roomId: roomId,
        userId: u1.uid,
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
        title: 'Secret Title',
        notes: 'Secret Notes',
      ),
    );

    final list = await m2.api.fetchBookings(
      from: start.subtract(const Duration(hours: 1)),
      to: start.add(const Duration(hours: 2)),
      roomId: roomId,
    );
    final seen = list.firstWhere((x) => x.id == b.id);
    expect(seen.title, isNull);
    expect(seen.notes, isNull);

    await adminStack.api.deleteRoom(roomId);
  });

  test('14. check-in outside window gives app error without crash', () async {
    final stack = await makeStack();
    await stack.auth.login(adminEmail, password);
    final user = stack.store.lastUser!;
    final roomId = 'rm_${runId}_14';
    await stack.api.upsertRoom(
      Room(id: roomId, name: 'Room 14', capacity: 4, location: 'F1'),
    );

    final start = nextWeekdaySlot(7, 10);
    final b = await stack.api.putBooking(
      Booking(
        id: '$runHex-0000-4000-8000-000000000014',
        roomId: roomId,
        userId: user.uid,
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
        title: 'Check-in Test',
      ),
    );

    await expectLater(
      () => stack.api.checkInBooking(b.id),
      throwsA(
        isA<BookingValidationException>().having(
          (e) => e.message,
          'message',
          'Check-in window is not open',
        ),
      ),
    );

    await stack.api.deleteRoom(roomId);
  });

  test('15. admin password reset, role change, and deactivation', () async {
    final adminStack = await makeStack();
    await adminStack.auth.login(adminEmail, password);

    final memberStack = await makeStack();
    final email = 'm15_$runId@example.test';
    final member = await memberStack.auth.register(
      email: email,
      password: password,
      fullName: 'Member 15',
      employeeId: 'EMP-$runId-15',
      department: 'Eng',
    );

    final reset = await adminStack.api.createPasswordResetCode(member.uid);
    expect(reset.code, isNotEmpty);

    await memberStack.auth.resetPassword(
      email,
      reset.code,
      'new correct horse battery',
    );

    await memberStack.auth.login(email, 'new correct horse battery');

    final promoted = await adminStack.api.updateUser(member.uid, role: 'admin');
    expect(promoted.role, 'admin');

    final disabled =
        await adminStack.api.updateUser(member.uid, isActive: false);
    expect(disabled.isActive, isFalse);

    await expectLater(
      () => memberStack.api.fetchRooms(),
      throwsA(isA<ApiException>()),
    );
    expect(memberStack.store.accessToken, isNull);
    expect(memberStack.store.refreshToken, isNull);
    expect(memberStack.store.lastUser, isNull);
  });

  test('16. pagination returns complete rooms and bookings lists', () async {
    final stack = await makeStack();
    await stack.auth.login(adminEmail, password);
    final user = stack.store.lastUser!;

    final roomIds = <String>[
      'rm_${runId}_16_1',
      'rm_${runId}_16_2',
      'rm_${runId}_16_3',
    ];
    for (var i = 0; i < roomIds.length; i++) {
      await stack.api.upsertRoom(
        Room(
          id: roomIds[i],
          name: 'Paged Room ${i + 1}',
          capacity: 4,
          location: 'F1',
        ),
      );
    }

    final bookingIds = <String>[];
    final baseSlot = nextWeekdaySlot(10, 9);
    for (var i = 0; i < 5; i++) {
      final id = '$runHex-0000-4000-8000-00000000016$i';
      bookingIds.add(id);
      final slotStart = baseSlot.add(Duration(hours: i));
      await stack.api.putBooking(
        Booking(
          id: id,
          roomId: roomIds.first,
          userId: user.uid,
          startTime: slotStart,
          endTime: slotStart.add(const Duration(minutes: 30)),
          title: 'Paged Booking $i',
        ),
      );
    }

    final pagedApi = RemoteApi(stack.client, pageLimit: 2);
    final rooms = await pagedApi.fetchRooms();
    final matchedRooms =
        rooms.where((r) => roomIds.contains(r.id)).map((r) => r.id).toList();
    expect(matchedRooms, hasLength(roomIds.length));
    expect(matchedRooms.toSet(), roomIds.toSet());

    final bookings = await pagedApi.fetchBookings(
      from: baseSlot.subtract(const Duration(hours: 1)),
      to: baseSlot.add(const Duration(hours: 6)),
      roomId: roomIds.first,
    );
    final matchedBookings = bookings
        .where((b) => bookingIds.contains(b.id))
        .map((b) => b.id)
        .toList();
    expect(matchedBookings, hasLength(bookingIds.length));
    expect(matchedBookings.toSet(), bookingIds.toSet());

    for (final id in roomIds) {
      await stack.api.deleteRoom(id);
    }
  });
}
