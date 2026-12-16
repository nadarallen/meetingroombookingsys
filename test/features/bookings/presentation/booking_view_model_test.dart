import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/bookings/presentation/viewmodels/booking_view_model.dart';

import '../../../helpers/test_helpers.dart';

void main() {
  late LocalDatabase localDb;
  late FakeFirebaseFirestore firestore;
  late DatabaseSyncManager syncManager;
  late String? currentUserId;
  late BookingViewModel viewModel;

  setUp(() async {
    localDb = testLocalDatabase();
    firestore = fakeFirestore();
    syncManager = DatabaseSyncManager(
      localDatabase: localDb,
      remoteService: FirestoreService(firestore: firestore),
    );
    currentUserId = 'user-1';
    viewModel = BookingViewModel(
      syncManager: syncManager,
      localDatabase: localDb,
      currentUserId: () => currentUserId,
    );

    await localDb.upsertRoom(aRoom(id: 'room-1'));
    await localDb.upsertRoom(aRoom(id: 'room-2', name: 'Room Beta'));
    await localDb.upsertUser(anAppUser(id: 'user-1'));
  });

  tearDown(() async {
    viewModel.dispose();
    await syncManager.dispose();
    await localDb.close();
  });

  group('BookingViewModel', () {
    test('load sorts by startTime and filters by room', () async {
      final t0 = DateTime.utc(2026, 6, 15, 9, 0);
      await localDb.upsertBookings([
        aBooking(
          id: 'b-late',
          roomId: 'room-1',
          startTime: t0.add(const Duration(hours: 3)),
          endTime: t0.add(const Duration(hours: 4)),
        ),
        aBooking(
          id: 'b-other',
          roomId: 'room-2',
          startTime: t0.add(const Duration(hours: 1)),
          endTime: t0.add(const Duration(hours: 2)),
        ),
        aBooking(
          id: 'b-early',
          roomId: 'room-1',
          startTime: t0,
          endTime: t0.add(const Duration(hours: 1)),
        ),
      ]);

      await viewModel.load(roomId: 'room-1');

      expect(viewModel.bookings.map((b) => b.id), ['b-early', 'b-late']);
      expect(viewModel.loading, isFalse);
      expect(viewModel.error, isNull);
    });

    test('createBooking success returns true and refreshes', () async {
      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final end = start.add(const Duration(hours: 1));

      final ok = await viewModel.createBooking(
        roomId: 'room-1',
        start: start,
        end: end,
        title: 'Design Review',
      );

      expect(ok, isTrue);
      expect(viewModel.error, isNull);
      expect(viewModel.bookings, hasLength(1));
      expect(viewModel.bookings.first.title, 'Design Review');
    });

    test('createBooking conflict returns false with error', () async {
      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final end = start.add(const Duration(hours: 1));
      await localDb.upsertBooking(
        aBooking(
          id: 'existing',
          roomId: 'room-1',
          startTime: start,
          endTime: end,
        ),
      );

      final ok = await viewModel.createBooking(
        roomId: 'room-1',
        start: start.add(const Duration(minutes: 15)),
        end: end.add(const Duration(minutes: 15)),
        title: 'Conflicting Meeting',
      );

      expect(ok, isFalse);
      expect(viewModel.error, 'Room already booked for the selected slot.');
    });

    test('createBooking without user returns false', () async {
      currentUserId = null;
      final start = DateTime.utc(2026, 6, 15, 10, 0);

      final ok = await viewModel.createBooking(
        roomId: 'room-1',
        start: start,
        end: start.add(const Duration(hours: 1)),
      );

      expect(ok, isFalse);
      expect(viewModel.error, 'You must be signed in to create a booking.');
    });

    test('cancelBooking updates status', () async {
      final booking = aBooking(
        id: 'b-cancel',
        roomId: 'room-1',
        status: BookingStatus.confirmed,
      );
      await localDb.upsertBooking(booking);
      await firestore
          .collection('bookings')
          .doc('b-cancel')
          .set(booking.toCloudMap());
      await viewModel.load(roomId: 'room-1');

      final ok = await viewModel.cancelBooking('b-cancel');

      expect(ok, isTrue);
      expect(viewModel.bookings.single.status, BookingStatus.cancelled);
    });

    test('refresh reloads active room filter', () async {
      await localDb.upsertBooking(aBooking(id: 'b-1', roomId: 'room-1'));
      await viewModel.load(roomId: 'room-1');
      expect(viewModel.bookings, hasLength(1));

      await localDb.upsertBooking(
        aBooking(
          id: 'b-2',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 13, 0),
          endTime: DateTime.utc(2026, 6, 15, 14, 0),
        ),
      );
      await viewModel.refresh();
      expect(viewModel.bookings, hasLength(2));
    });

    test(
        'updateBooking handles unauthenticated, conflict, success, and clearError',
        () async {
      final t0 = DateTime.utc(2026, 6, 15, 9, 0);
      final b1 = aBooking(
        id: 'b-1',
        roomId: 'room-1',
        startTime: t0,
        endTime: t0.add(const Duration(hours: 1)),
        title: 'Original',
      );
      final b2 = aBooking(
        id: 'b-2',
        roomId: 'room-1',
        startTime: t0.add(const Duration(hours: 2)),
        endTime: t0.add(const Duration(hours: 3)),
        title: 'Slot Two',
      );
      await syncManager.createBooking(b1);
      await syncManager.createBooking(b2);
      await viewModel.load(roomId: 'room-1');

      // Unauthenticated guard.
      currentUserId = null;
      expect(
        await viewModel.updateBooking(
          bookingId: 'b-1',
          roomId: 'room-1',
          start: t0,
          end: t0.add(const Duration(hours: 1)),
          title: 'Nope',
        ),
        isFalse,
      );
      expect(viewModel.error, 'You must be signed in to update a booking.');
      viewModel.clearError();
      expect(viewModel.error, isNull);

      currentUserId = 'user-1';
      // Conflict with b2 returns false with conflict message.
      expect(
        await viewModel.updateBooking(
          bookingId: 'b-1',
          roomId: 'room-1',
          start: t0.add(const Duration(hours: 2)),
          end: t0.add(const Duration(hours: 3)),
          title: 'Conflict',
        ),
        isFalse,
      );
      expect(viewModel.error, 'Room already booked for the selected slot.');

      // Valid update succeeds and refreshes.
      expect(
        await viewModel.updateBooking(
          bookingId: 'b-1',
          roomId: 'room-1',
          start: t0,
          end: t0.add(const Duration(minutes: 45)),
          title: 'Updated Title',
        ),
        isTrue,
      );
      expect(viewModel.bookings.first.title, 'Updated Title');
    });
  });
}
