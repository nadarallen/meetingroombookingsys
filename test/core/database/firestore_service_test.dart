import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/slot_day.dart';

import '../../helpers/test_helpers.dart';

class _ReadOnlyTransaction implements Transaction {
  _ReadOnlyTransaction(this._inner);
  final Transaction _inner;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) =>
      _inner.get(documentReference);

  @override
  Transaction delete(DocumentReference<Object?> documentReference) => this;

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) =>
      this;

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) =>
      this;
}

class _ScriptedTransactionFirestore extends FakeFirebaseFirestore {
  _ScriptedTransactionFirestore({
    required this.failCount,
    this.onPermissionDenied,
  });

  final int failCount;
  final Future<void> Function(int attempt, FakeFirebaseFirestore db)?
      onPermissionDenied;
  int attempts = 0;

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    attempts++;
    if (attempts <= failCount) {
      // Simulate a rejected transaction: allow reads, discard writes, then
      // throw permission-denied.
      try {
        await super.runTransaction(
          (tx) async {
            await transactionHandler(_ReadOnlyTransaction(tx));
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          },
          timeout: timeout,
          maxAttempts: maxAttempts,
        );
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
        if (onPermissionDenied != null) {
          await onPermissionDenied!(attempts, this);
        }
        rethrow;
      }
    }
    return super.runTransaction(
      transactionHandler,
      timeout: timeout,
      maxAttempts: maxAttempts,
    );
  }
}

void main() {
  late FakeFirebaseFirestore firestore;
  late FirestoreService service;

  Future<void> noDelay(Duration _) async {}

  setUp(() {
    firestore = fakeFirestore();
    service = FirestoreService(firestore: firestore, delay: noDelay);
  });

  Future<Map<String, dynamic>?> getDayDoc(String roomId, int day) async {
    final snap = await firestore
        .collection('rooms')
        .doc(roomId)
        .collection('days')
        .doc(day.toString())
        .get();
    return snap.data();
  }

  group('FirestoreService', () {
    test('createBooking writes booking fields (day, slots) and day document',
        () async {
      final start = DateTime.utc(2026, 6, 15, 3, 30);
      final end = DateTime.utc(2026, 6, 15, 4, 30);
      final booking = aBooking(
        id: 'b-1',
        roomId: 'room-1',
        title: 'Architecture Sync',
        startTime: start,
        endTime: end,
      );
      final expected = SlotDay.of(start, end);

      await service.createBookingWithConflictCheck(booking);

      final doc = await firestore.collection('bookings').doc('b-1').get();
      expect(doc.exists, isTrue);
      expect(doc.data()?['roomId'], 'room-1');
      expect(doc.data()?['userId'], booking.userId);
      expect(doc.data()?['title'], 'Architecture Sync');
      expect(doc.data()?['status'], 'confirmed');
      expect(doc.data()?['day'], expected.day);
      expect(doc.data()?['slots'], expected.slots);

      final dayDoc = await getDayDoc('room-1', expected.day);
      expect(dayDoc?['taken'], expected.slots);
      expect(dayDoc?['lastBooking'], 'b-1');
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

    test('adjacent bookings on the same room and day succeed', () async {
      final base = DateTime.utc(2026, 6, 15, 3, 30);
      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-1',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(minutes: 30)),
        ),
      );
      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-2',
          roomId: 'room-1',
          startTime: base.add(const Duration(minutes: 30)),
          endTime: base.add(const Duration(minutes: 60)),
        ),
      );

      final sd = SlotDay.of(base, base.add(const Duration(minutes: 60)));
      final dayDoc = await getDayDoc('room-1', sd.day);
      expect(dayDoc?['taken'], sd.slots);
      expect(dayDoc?['lastBooking'], 'b-2');
    });

    test('re-sending an accepted create is harmless', () async {
      final start = DateTime.utc(2026, 6, 15, 3, 30);
      final end = DateTime.utc(2026, 6, 15, 4, 0);
      final booking = aBooking(
        id: 'b-1',
        roomId: 'room-1',
        startTime: start,
        endTime: end,
      );

      await service.createBookingWithConflictCheck(booking);
      await service.createBookingWithConflictCheck(booking);

      final sd = SlotDay.of(start, end);
      final dayDoc = await getDayDoc('room-1', sd.day);
      expect(dayDoc?['taken'], sd.slots);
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
      await service.createBookingWithConflictCheck(booking);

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

    test(
        'deleteBooking: missing booking counts as deleted, denied existing fails',
        () async {
      await service.deleteBooking('b-missing');

      final scripted = _ScriptedTransactionFirestore(failCount: 2);
      final scriptedService =
          FirestoreService(firestore: scripted, delay: noDelay);
      await scripted
          .collection('bookings')
          .doc('b-kept')
          .set({'status': 'confirmed'});

      await expectLater(
        scriptedService.deleteBooking('b-kept'),
        throwsA(isA<FirebaseException>()
            .having((e) => e.code, 'code', 'permission-denied')),
      );
    });

    test('a booking read back from Firestore keeps its start and end times',
        () async {
      final start = DateTime.utc(2030, 5, 6, 9, 30);
      final end = DateTime.utc(2030, 5, 6, 10, 45);
      await service.createBookingWithConflictCheck(
        aBooking(id: 'b-times', startTime: start, endTime: end),
      );

      final stored =
          await firestore.collection('bookings').doc('b-times').get();
      expect(stored.data()!['startTime'], isA<Timestamp>());

      final bookings = await service.fetchBookings();
      final readBack = bookings.singleWhere((b) => b.id == 'b-times');
      expect(readBack.startTime.toUtc(), start);
      expect(readBack.endTime.toUtc(), end);
    });
  });

  group('day document moves and releases', () {
    test('move same day, other day, and other room', () async {
      final start = DateTime.utc(2026, 7, 1, 3, 30);
      final end = DateTime.utc(2026, 7, 1, 4, 30);
      final booking = aBooking(
        id: 'b-move',
        roomId: 'room-1',
        startTime: start,
        endTime: end,
      );
      await service.createBookingWithConflictCheck(booking);

      // Move same day: +30 min
      final sameDayStart = start.add(const Duration(minutes: 30));
      final sameDayEnd = end.add(const Duration(minutes: 30));
      await service.updateBookingWithConflictCheck(
        booking.copyWith(startTime: sameDayStart, endTime: sameDayEnd),
      );
      final sd1 = SlotDay.of(sameDayStart, sameDayEnd);
      expect((await getDayDoc('room-1', sd1.day))?['taken'], sd1.slots);

      // Move other day
      final nextDayStart = sameDayStart.add(const Duration(days: 1));
      final nextDayEnd = sameDayEnd.add(const Duration(days: 1));
      await service.updateBookingWithConflictCheck(
        booking.copyWith(startTime: nextDayStart, endTime: nextDayEnd),
      );
      final sd2 = SlotDay.of(nextDayStart, nextDayEnd);
      expect((await getDayDoc('room-1', sd1.day))?['taken'], isEmpty);
      expect((await getDayDoc('room-1', sd2.day))?['taken'], sd2.slots);

      // Move other room
      await service.updateBookingWithConflictCheck(
        booking.copyWith(
          roomId: 'room-2',
          startTime: nextDayStart,
          endTime: nextDayEnd,
        ),
      );
      expect((await getDayDoc('room-1', sd2.day))?['taken'], isEmpty);
      expect((await getDayDoc('room-2', sd2.day))?['taken'], sd2.slots);
    });

    test('cancel, noShow, completed, and delete release only own slots',
        () async {
      final base = DateTime.utc(2026, 7, 1, 3, 30);
      final sdOther = SlotDay.of(base, base.add(const Duration(minutes: 30)));
      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-other',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(minutes: 30)),
        ),
      );

      for (final status in [
        BookingStatus.cancelled,
        BookingStatus.noShow,
        BookingStatus.completed,
      ]) {
        final s = base.add(const Duration(minutes: 30));
        final e = base.add(const Duration(minutes: 60));
        final sdNew = SlotDay.of(s, e);
        final id = 'b-rel-${status.name}';
        await service.createBookingWithConflictCheck(
          aBooking(id: id, roomId: 'room-1', startTime: s, endTime: e),
        );
        expect(
          (await getDayDoc('room-1', sdOther.day))?['taken'],
          [...sdOther.slots, ...sdNew.slots],
        );
        await service.updateBookingStatus(id, status);
        expect(
            (await getDayDoc('room-1', sdOther.day))?['taken'], sdOther.slots);
      }

      // Delete releases own slots and keeps b-other's
      final s = base.add(const Duration(minutes: 30));
      final e = base.add(const Duration(minutes: 60));
      final sdDel = SlotDay.of(s, e);
      await service.createBookingWithConflictCheck(
        aBooking(id: 'b-del', roomId: 'room-1', startTime: s, endTime: e),
      );
      expect(
        (await getDayDoc('room-1', sdOther.day))?['taken'],
        [...sdOther.slots, ...sdDel.slots],
      );
      await service.deleteBooking('b-del');
      expect((await getDayDoc('room-1', sdOther.day))?['taken'], sdOther.slots);
    });

    test('title edit and check-in leave the day document alone', () async {
      final start = DateTime.utc(2026, 7, 1, 3, 30);
      final end = DateTime.utc(2026, 7, 1, 4, 0);
      final booking = aBooking(
        id: 'b-keep',
        roomId: 'room-1',
        title: 'Original',
        startTime: start,
        endTime: end,
      );
      await service.createBookingWithConflictCheck(booking);

      // Seed a distinct lastBooking to verify the day doc is not rewritten.
      final sd = SlotDay.of(start, end);
      await firestore
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(sd.day.toString())
          .set({'taken': sd.slots, 'lastBooking': 'sentinel'});

      await service.updateBookingWithConflictCheck(
        booking.copyWith(title: 'Renamed'),
      );
      expect((await getDayDoc('room-1', sd.day))?['lastBooking'], 'sentinel');

      await service.checkInBooking('b-keep');
      expect((await getDayDoc('room-1', sd.day))?['lastBooking'], 'sentinel');
    });
  });

  group('transaction retry on permission-denied', () {
    test('lost race then success', () async {
      final start = DateTime.utc(2026, 7, 1, 3, 30);
      final end = DateTime.utc(2026, 7, 1, 4, 0);
      final sd = SlotDay.of(start, end);

      final scripted = _ScriptedTransactionFirestore(
        failCount: 1,
        onPermissionDenied: (attempt, db) async {
          // Another booking took unrelated slots on the same day.
          await db
              .collection('rooms')
              .doc('room-1')
              .collection('days')
              .doc(sd.day.toString())
              .set({
            'taken': [0, 1],
            'lastBooking': 'b-other',
          });
        },
      );
      final scriptedService =
          FirestoreService(firestore: scripted, delay: noDelay);

      await scriptedService.createBookingWithConflictCheck(
        aBooking(id: 'b-win', roomId: 'room-1', startTime: start, endTime: end),
      );

      expect(scripted.attempts, 2);
      final dayDoc = await scripted
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(sd.day.toString())
          .get();
      expect(dayDoc.data()?['taken'], [0, 1, ...sd.slots]);
    });

    test('slot really taken gives BookingConflictException', () async {
      final start = DateTime.utc(2026, 7, 1, 3, 30);
      final end = DateTime.utc(2026, 7, 1, 4, 0);
      final sd = SlotDay.of(start, end);

      final scripted = _ScriptedTransactionFirestore(
        failCount: 1,
        onPermissionDenied: (attempt, db) async {
          await db
              .collection('rooms')
              .doc('room-1')
              .collection('days')
              .doc(sd.day.toString())
              .set({
            'taken': sd.slots,
            'lastBooking': 'b-other',
          });
        },
      );
      final scriptedService =
          FirestoreService(firestore: scripted, delay: noDelay);

      await expectLater(
        scriptedService.createBookingWithConflictCheck(
          aBooking(
              id: 'b-lose', roomId: 'room-1', startTime: start, endTime: end),
        ),
        throwsA(isA<BookingConflictException>()),
      );
      expect(scripted.attempts, 1);
    });

    test('unchanged refusal rethrows permission-denied after 2 tries',
        () async {
      final start = DateTime.utc(2026, 7, 1, 3, 30);
      final end = DateTime.utc(2026, 7, 1, 4, 0);

      final scripted = _ScriptedTransactionFirestore(failCount: 5);
      final scriptedService =
          FirestoreService(firestore: scripted, delay: noDelay);

      await expectLater(
        scriptedService.createBookingWithConflictCheck(
          aBooking(
              id: 'b-deny', roomId: 'room-1', startTime: start, endTime: end),
        ),
        throwsA(isA<FirebaseException>()
            .having((e) => e.code, 'code', 'permission-denied')),
      );
      expect(scripted.attempts, 2);
    });

    test('endless races give aborted', () async {
      final start = DateTime.utc(2026, 7, 1, 3, 30);
      final end = DateTime.utc(2026, 7, 1, 4, 0);
      final sd = SlotDay.of(start, end);

      final scripted = _ScriptedTransactionFirestore(
        failCount: 10,
        onPermissionDenied: (attempt, db) async {
          await db
              .collection('rooms')
              .doc('room-1')
              .collection('days')
              .doc(sd.day.toString())
              .set({
            'taken': [attempt],
            'lastBooking': 'b-other-$attempt',
          });
        },
      );
      final scriptedService =
          FirestoreService(firestore: scripted, delay: noDelay);

      await expectLater(
        scriptedService.createBookingWithConflictCheck(
          aBooking(
              id: 'b-abort', roomId: 'room-1', startTime: start, endTime: end),
        ),
        throwsA(
            isA<FirebaseException>().having((e) => e.code, 'code', 'aborted')),
      );
      expect(scripted.attempts, 8);
    });

    test('same create sent twice succeeds without false conflict', () async {
      final start = DateTime.utc(2026, 6, 15, 9, 0);
      final end = DateTime.utc(2026, 6, 15, 10, 0);
      final slotDay = SlotDay.of(start, end);
      final booking = aBooking(
        id: 'b-dup',
        roomId: 'room-1',
        startTime: start,
        endTime: end,
      );

      late _ScriptedTransactionFirestore scripted;
      scripted = _ScriptedTransactionFirestore(
        failCount: 1,
        onPermissionDenied: (_, db) async {
          await FirestoreService(firestore: db, delay: noDelay)
              .createBookingWithConflictCheck(booking);
        },
      );
      final scriptedService =
          FirestoreService(firestore: scripted, delay: noDelay);

      await scriptedService.createBookingWithConflictCheck(booking);

      final daySnap = await scripted
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(slotDay.day.toString())
          .get();
      expect(daySnap.data()?['taken'], slotDay.slots);
    });

    test('same move to another day sent twice succeeds without false conflict',
        () async {
      final oldStart = DateTime.utc(2026, 6, 15, 9, 0);
      final oldEnd = DateTime.utc(2026, 6, 15, 10, 0);
      final newStart = DateTime.utc(2026, 6, 16, 11, 0);
      final newEnd = DateTime.utc(2026, 6, 16, 12, 0);
      final oldDay = SlotDay.of(oldStart, oldEnd);
      final newDay = SlotDay.of(newStart, newEnd);
      final initial = aBooking(
        id: 'b-move-dup',
        roomId: 'room-1',
        startTime: oldStart,
        endTime: oldEnd,
      );
      final moved = initial.copyWith(startTime: newStart, endTime: newEnd);

      late _ScriptedTransactionFirestore scripted;
      scripted = _ScriptedTransactionFirestore(
        failCount: 1,
        onPermissionDenied: (_, db) async {
          await FirestoreService(firestore: db, delay: noDelay)
              .updateBookingWithConflictCheck(moved);
        },
      );
      final scriptedService =
          FirestoreService(firestore: scripted, delay: noDelay);
      scripted.attempts = 1; // Let the setup create through.
      await scriptedService.createBookingWithConflictCheck(initial);
      scripted.attempts = 0; // Refuse the move once.

      await scriptedService.updateBookingWithConflictCheck(moved);

      final oldDaySnap = await scripted
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(oldDay.day.toString())
          .get();
      final newDaySnap = await scripted
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(newDay.day.toString())
          .get();
      expect(oldDaySnap.data()?['taken'], isEmpty);
      expect(newDaySnap.data()?['taken'], newDay.slots);
    });

    test('out-of-range optional numbers do not drop a booking', () async {
      final start = DateTime.utc(2026, 6, 15, 9);
      final booking = aBooking(
        id: 'b-odd',
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
      );
      await firestore.collection('bookings').doc('b-odd').set({
        ...booking.toCloudMap(),
        'noShowRiskScore': double.nan,
        'createdAt': 9000000000000000000,
        'updatedAt': -9000000000000000000,
      });

      final fetched = await service.fetchBookings();

      expect(fetched.map((b) => b.id), ['b-odd']);
      expect(fetched.single.noShowRiskScore, isNull);
    });

    test('day document seeded with doubles allows create and stores ints',
        () async {
      final start = DateTime.utc(2026, 6, 15, 2, 0);
      final end = DateTime.utc(2026, 6, 15, 3, 0);
      final slotDay = SlotDay.of(start, end);
      await firestore
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(slotDay.day.toString())
          .set({
        'taken': [0.0, 1.0],
      });

      await service.createBookingWithConflictCheck(
        aBooking(
          id: 'b-dbl',
          roomId: 'room-1',
          startTime: start,
          endTime: end,
        ),
      );

      final dayDoc = await getDayDoc('room-1', slotDay.day);
      final taken = dayDoc?['taken'] as List<dynamic>;
      expect(taken, [0, 1, ...slotDay.slots]);
      expect(taken.every((e) => e is int), isTrue);
    });

    test('cancelling booking without status releases its slots', () async {
      final start = DateTime.utc(2026, 6, 15, 9, 0);
      final end = DateTime.utc(2026, 6, 15, 10, 0);
      final slotDay = SlotDay.of(start, end);
      await firestore.collection('bookings').doc('b-nostatus').set({
        'roomId': 'room-1',
        'userId': 'user-1',
        'startTime': start,
        'endTime': end,
        'day': slotDay.day,
        'slots': slotDay.slots,
      });
      await firestore
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(slotDay.day.toString())
          .set({'taken': slotDay.slots});

      await service.updateBookingStatus('b-nostatus', BookingStatus.cancelled);

      final dayDoc = await getDayDoc('room-1', slotDay.day);
      expect(dayDoc?['taken'], isEmpty);
    });

    test('cancelling already cancelled booking completes without writing',
        () async {
      final start = DateTime.utc(2026, 6, 15, 9, 0);
      final end = DateTime.utc(2026, 6, 15, 10, 0);
      final originalUpdatedAt = DateTime.utc(2026, 6, 15, 8, 0);
      await firestore.collection('bookings').doc('b-already-cancelled').set({
        'roomId': 'room-1',
        'userId': 'user-1',
        'startTime': start,
        'endTime': end,
        'status': BookingStatus.cancelled.name,
        'updatedAt': originalUpdatedAt,
      });

      await service.updateBookingStatus(
        'b-already-cancelled',
        BookingStatus.cancelled,
        updatedAt: DateTime.utc(2026, 6, 15, 12, 0),
      );

      final snap = await firestore
          .collection('bookings')
          .doc('b-already-cancelled')
          .get();
      expect(
        (snap.data()?['updatedAt'] as Timestamp).toDate().toUtc(),
        originalUpdatedAt,
      );
    });

    test('title edit when day document lost slots leaves day document alone',
        () async {
      final start = DateTime.utc(2026, 6, 15, 9, 0);
      final end = DateTime.utc(2026, 6, 15, 10, 0);
      final slotDay = SlotDay.of(start, end);
      final booking = aBooking(
        id: 'b-title-only',
        roomId: 'room-1',
        title: 'Old Title',
        startTime: start,
        endTime: end,
      );
      await service.createBookingWithConflictCheck(booking);
      await firestore
          .collection('rooms')
          .doc('room-1')
          .collection('days')
          .doc(slotDay.day.toString())
          .set({'taken': <int>[], 'marker': 'untouched'});

      await service.updateBookingWithConflictCheck(
        booking.copyWith(title: 'New Title'),
      );

      final bookingSnap =
          await firestore.collection('bookings').doc('b-title-only').get();
      expect(bookingSnap.data()?['title'], 'New Title');
      final dayDoc = await getDayDoc('room-1', slotDay.day);
      expect(dayDoc?['taken'], isEmpty);
      expect(dayDoc?['marker'], 'untouched');
    });

    test(
        'fetchBookings and listenToBookings tolerate bad optional fields and skip bad docs',
        () async {
      final start = DateTime.utc(2026, 6, 15, 9, 0);
      final end = DateTime.utc(2026, 6, 15, 10, 0);
      await firestore.collection('bookings').doc('b-num-title').set({
        'roomId': 'room-1',
        'userId': 'user-1',
        'startTime': start,
        'endTime': end,
        'title': 123,
      });
      await firestore.collection('bookings').doc('b-bad-room').set({
        'roomId': 5,
        'userId': 'user-1',
        'startTime': start,
        'endTime': end,
      });

      final fetched = await service.fetchBookings();
      expect(fetched.map((b) => b.id), ['b-num-title']);
      expect(fetched.single.title, isNull);

      final streamed = await service.listenToBookings().first;
      expect(streamed.map((b) => b.id), ['b-num-title']);
      expect(streamed.single.title, isNull);
    });

    test('fetchUsers tolerates numeric department as null', () async {
      await firestore.collection('users').doc('u-num-dept').set({
        'email': 'asha@example.com',
        'department': 42,
      });

      final users = await service.fetchUsers();
      expect(users.map((u) => u.id), ['u-num-dept']);
      expect(users.single.department, isNull);
    });
  });

  group('settings', () {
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
