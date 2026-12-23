import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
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
}
