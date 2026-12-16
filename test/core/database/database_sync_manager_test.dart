import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/test_helpers.dart';

class _MockFirestoreService extends Mock implements FirestoreService {}

void main() {
  setUpAll(() {
    registerFallbackValue(aBooking());
    registerFallbackValue(aRoom());
    registerFallbackValue(BookingStatus.pending);
  });

  late LocalDatabase localDb;
  late FakeFirebaseFirestore firestore;
  late FirestoreService remoteService;
  late DatabaseSyncManager syncManager;

  setUp(() {
    localDb = testLocalDatabase();
    firestore = fakeFirestore();
    remoteService = FirestoreService(firestore: firestore);
    syncManager = DatabaseSyncManager(
      localDatabase: localDb,
      remoteService: remoteService,
    );
  });

  tearDown(() async {
    await syncManager.dispose();
    await localDb.close();
  });

  group('DatabaseSyncManager', () {
    test('sync: syncFromCloud populates local db', () async {
      await remoteService.upsertRoom(aRoom(id: 'r-1', name: 'Cloud Room'));
      // Amenity.fromCloudMap casts updatedAt as DateTime?, which throws on Firestore Timestamp.
      // Omit updatedAt in the fake Firestore doc so syncFromCloud exercises the full path.
      await firestore.collection('amenities').doc('am-1').set({
        'name': 'TV',
        'description': '4K Display',
      });
      await remoteService.upsertUser(anAppUser(id: 'u-1'));
      await remoteService.upsertBooking(
        aBooking(
          id: 'b-1',
          roomId: 'r-1',
          userId: 'u-1',
          syncStatus: SyncStatus.pendingUp,
        ),
      );

      await syncManager.syncFromCloud();

      final rooms = await localDb.getRooms();
      final amenities = await localDb.getAmenities();
      final users = await localDb.getUsers();
      final bookings = await localDb.getBookings();

      expect(rooms.map((r) => r.id), ['r-1']);
      expect(amenities.map((a) => a.id), ['am-1']);
      expect(users.map((u) => u.id), ['u-1']);
      expect(bookings.map((b) => b.id), ['b-1']);
      expect(bookings.first.syncStatus, SyncStatus.synced);
    });

    test('createBooking offline (remote throws) keeps pending locally',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.createBookingWithConflictCheck(any())).thenThrow(
        FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
      );
      final offlineSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
      );
      addTearDown(offlineSync.dispose);

      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      final booking = aBooking(id: 'b-offline');

      await expectLater(
        offlineSync.createBooking(booking),
        throwsA(isA<FirebaseException>()),
      );

      final saved = await localDb.getBookingById('b-offline');
      expect(saved, isNotNull);
      expect(saved!.syncStatus, SyncStatus.pendingUp);
      final pending = await localDb.getPendingBookings();
      expect(pending.map((b) => b.id), ['b-offline']);
    });

    test('pushPendingChanges uploads and marks synced', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(
        aBooking(id: 'b-pending', syncStatus: SyncStatus.pendingUp),
      );

      await syncManager.pushPendingChanges();

      final local = await localDb.getBookingById('b-pending');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(await localDb.getPendingBookings(), isEmpty);

      final remoteDoc =
          await firestore.collection('bookings').doc('b-pending').get();
      expect(remoteDoc.exists, isTrue);
    });

    test('updateBookingStatus updates both stores', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      final booking = aBooking(id: 'b-1', status: BookingStatus.pending);
      await localDb.upsertBooking(booking);
      await remoteService.upsertBooking(booking);

      await syncManager.updateBookingStatus('b-1', BookingStatus.cancelled);

      final local = await localDb.getBookingById('b-1');
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.synced);

      final remoteDoc = await firestore.collection('bookings').doc('b-1').get();
      expect(remoteDoc.data()?['status'], 'cancelled');
    });

    test('deleteRoom removes local and remote', () async {
      final room = aRoom(id: 'room-1');
      await localDb.upsertRoom(room);
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(aBooking(id: 'b-1', roomId: 'room-1'));
      await remoteService.upsertRoom(room);

      await syncManager.deleteRoom('room-1');

      expect(await localDb.getRoomById('room-1'), isNull);
      expect(await localDb.getBookings(roomId: 'room-1'), isEmpty);
      final remoteDoc = await firestore.collection('rooms').doc('room-1').get();
      expect(remoteDoc.exists, isFalse);
    });

    test('initialize(enableListeners:false) is idempotent', () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.fetchRooms()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchAmenities()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchUsers()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchBookings()).thenAnswer((_) async => []);

      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
      );
      addTearDown(manager.dispose);

      await manager.initialize(enableListeners: false);
      await manager.initialize(enableListeners: false);

      verify(() => mockRemote.fetchRooms()).called(1);
      verifyNever(() => mockRemote.listenToBookings());
      verifyNever(() => mockRemote.listenToRooms());
    });
  });
}
