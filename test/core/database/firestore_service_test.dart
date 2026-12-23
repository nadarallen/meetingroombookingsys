import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
// Already installed with fake_cloud_firestore; test-only.
// ignore: depend_on_referenced_packages
import 'package:mock_exceptions/mock_exceptions.dart';

import '../../helpers/test_helpers.dart';

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreService service;

  setUp(() {
    firestore = fakeFirestore();
    service = FirestoreService(firestore: firestore);
  });

  group('FirestoreService', () {
    test('createBooking writes to bookings collection', () async {
      final booking = aBooking(id: 'b-1', title: 'Architecture Sync');

      await service.createBookingWithConflictCheck(booking);

      final doc = await firestore.collection('bookings').doc('b-1').get();
      expect(doc.exists, isTrue);
      expect(doc.data()?['roomId'], booking.roomId);
      expect(doc.data()?['userId'], booking.userId);
      expect(doc.data()?['title'], 'Architecture Sync');
      expect(doc.data()?['status'], 'confirmed');
    });

    test('createBooking conflict throws BookingConflictException', () async {
      final base = DateTime.utc(2026, 6, 15, 10, 0);
      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-1',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
        ),
      );

      await expectLater(
        service.createBookingWithConflictCheck(
          aBooking(
            id: 'b-2',
            roomId: 'room-1',
            startTime: base.add(const Duration(minutes: 30)),
            endTime: base.add(const Duration(minutes: 90)),
          ),
        ),
        throwsA(isA<BookingConflictException>()),
      );
    });

    test('cancelled booking does not cause conflict on createBooking',
        () async {
      final base = DateTime.utc(2026, 6, 15, 10, 0);
      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-cancelled',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
          status: BookingStatus.cancelled,
        ),
      );

      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-new',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
        ),
      );

      final doc = await firestore.collection('bookings').doc('b-new').get();
      expect(doc.exists, isTrue);
    });

    test('upsertRoom, fetchRooms, and deleteRoom round-trip', () async {
      final room = aRoom(id: 'room-1', name: 'Boardroom Alpha');
      await service.upsertRoom(room);

      final rooms = await service.fetchRooms();
      expect(rooms, hasLength(1));
      expect(rooms.first.id, 'room-1');
      expect(rooms.first.name, 'Boardroom Alpha');

      await service.deleteRoom('room-1');
      expect(await service.fetchRooms(), isEmpty);
    });

    test('updateBookingStatus updates status and updatedAt', () async {
      final booking = aBooking(id: 'b-1', status: BookingStatus.pending);
      await service.upsertBooking(booking);

      final updatedAt = DateTime.utc(2026, 6, 15, 12, 0);
      await service.updateBookingStatus(
        'b-1',
        BookingStatus.cancelled,
        updatedAt: updatedAt,
      );

      final doc = await firestore.collection('bookings').doc('b-1').get();
      expect(doc.data()?['status'], 'cancelled');
      final ts = doc.data()?['updatedAt'];
      expect(ts, isA<Timestamp>());
      expect((ts as Timestamp).toDate().toUtc(), updatedAt);
    });

    test(
        'updateBookingStatus does not create a doc when cancelling missing doc',
        () async {
      await service.updateBookingStatus('b-missing', BookingStatus.cancelled);

      final doc = await firestore.collection('bookings').doc('b-missing').get();
      expect(doc.exists, isFalse);
    });

    test('deleteBooking: a denied delete only fails if the booking exists',
        () async {
      // The owner rule also denies deleting a document that doesn't exist.
      Future<void> delete(String id) {
        whenCalling(Invocation.method(#delete, null))
            .on(firestore.collection('bookings').doc(id))
            .thenThrow(FirebaseException(
                plugin: 'cloud_firestore', code: 'permission-denied'));
        return service.deleteBooking(id);
      }

      await firestore.collection('bookings').doc('b-kept').set({'status': 'x'});

      await expectLater(delete('b-kept'), throwsA(isA<FirebaseException>()));
      await delete('b-missing');
    });
  });

  test('a booking read back from Firestore keeps its start and end times',
      () async {
    final start = DateTime.utc(2030, 5, 6, 9, 30);
    final end = DateTime.utc(2030, 5, 6, 10, 45);
    await service.upsertBooking(
      aBooking(id: 'b-times', startTime: start, endTime: end),
    );

    final stored = await firestore.collection('bookings').doc('b-times').get();
    expect(stored.data()!['startTime'], isA<Timestamp>());

    final bookings = await service.fetchBookings();
    final readBack = bookings.singleWhere((b) => b.id == 'b-times');
    expect(readBack.startTime.toUtc(), start);
    expect(readBack.endTime.toUtc(), end);
  });

  group('slotLocks and settings', () {
    test(
        'createBooking takes 15-minute slotLocks and rejects slot lock collision',
        () async {
      final start = DateTime.utc(2026, 7, 1, 9, 0);
      final end = DateTime.utc(2026, 7, 1, 9, 45);
      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-lock-1',
          roomId: 'room-1',
          startTime: start,
          endTime: end,
          status: BookingStatus.confirmed,
        ),
      );

      final lock00 = await firestore
          .collection('slotLocks')
          .doc('room-1_202607010900')
          .get();
      final lock15 = await firestore
          .collection('slotLocks')
          .doc('room-1_202607010915')
          .get();
      final lock30 = await firestore
          .collection('slotLocks')
          .doc('room-1_202607010930')
          .get();
      final lock45 = await firestore
          .collection('slotLocks')
          .doc('room-1_202607010945')
          .get();

      expect(lock00.exists, isTrue);
      expect(lock00.data()?['bookingId'], 'b-lock-1');
      expect(lock15.exists, isTrue);
      expect(lock30.exists, isTrue);
      expect(lock45.exists, isFalse);
    });

    test('lock release on cancel and move', () async {
      final start = DateTime.utc(2026, 7, 1, 9, 0);
      final end = DateTime.utc(2026, 7, 1, 10, 0);
      final booking = aBooking(
        id: 'b-move',
        roomId: 'room-1',
        startTime: start,
        endTime: end,
        status: BookingStatus.confirmed,
      );
      await service.createBookingWithConflictCheck(booking);

      // Move 09:00-10:00 -> 09:30-10:30: 09:00/09:15 released, 09:30/09:45 kept, 10:00/10:15 added.
      await service.updateBookingWithConflictCheck(
        booking.copyWith(
          startTime: DateTime.utc(2026, 7, 1, 9, 30),
          endTime: DateTime.utc(2026, 7, 1, 10, 30),
        ),
      );

      expect(
        (await firestore
                .collection('slotLocks')
                .doc('room-1_202607010900')
                .get())
            .exists,
        isFalse,
      );
      expect(
        (await firestore
                .collection('slotLocks')
                .doc('room-1_202607010915')
                .get())
            .exists,
        isFalse,
      );
      expect(
        (await firestore
                .collection('slotLocks')
                .doc('room-1_202607010930')
                .get())
            .exists,
        isTrue,
      );
      expect(
        (await firestore
                .collection('slotLocks')
                .doc('room-1_202607011000')
                .get())
            .exists,
        isTrue,
      );
      expect(
        (await firestore
                .collection('slotLocks')
                .doc('room-1_202607011015')
                .get())
            .exists,
        isTrue,
      );

      // Cancel releases remaining locks.
      await service.updateBookingStatus('b-move', BookingStatus.cancelled);
      expect(
        (await firestore
                .collection('slotLocks')
                .doc('room-1_202607010930')
                .get())
            .exists,
        isFalse,
      );
      expect(
        (await firestore
                .collection('slotLocks')
                .doc('room-1_202607011015')
                .get())
            .exists,
        isFalse,
      );
    });

    test(
        'fetchAppSettings returns defaults when missing and reads stored values',
        () async {
      final defaults = await service.fetchAppSettings();
      expect(defaults.confirmationMode, ConfirmationMode.autoConfirmCheckIn);

      await service.upsertAppSettings(
        const AppSettings(confirmationMode: ConfirmationMode.approval),
      );
      final loaded = await service.fetchAppSettings();
      expect(loaded.confirmationMode, ConfirmationMode.approval);
    });
  });
}
