import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'models/amenity.dart';
import 'models/app_settings.dart';
import 'models/app_user.dart';
import 'models/booking.dart';
import 'models/room.dart';
import 'slot_day.dart';

const String roomAlreadyBookedMessage =
    'That room is already booked at this time. Pick another time or room.';

class BookingConflictException implements Exception {
  BookingConflictException(this.message);
  final String message;

  @override
  String toString() => 'BookingConflictException(message: $message)';
}

/// The cloud copy is terminal (e.g. cancelled/rejected), so an edit must not revive it.
class BookingCancelledException extends BookingConflictException {
  BookingCancelledException() : super('This booking has been cancelled.');
}

class BookingCrossesMidnightException extends BookingConflictException {
  BookingCrossesMidnightException()
      : super(
            'A booking must end by midnight. Start earlier or make it shorter.');
}

class FirestoreService {
  FirestoreService({
    FirebaseFirestore? firestore,
    Future<void> Function(Duration)? delay,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _delay = delay ?? Future<void>.delayed;

  static const int _maxTransactionAttempts = 8;

  final FirebaseFirestore _firestore;
  final Future<void> Function(Duration) _delay;
  final Random _random = Random();

  CollectionReference<Map<String, dynamic>> get _roomsCollection =>
      _firestore.collection('rooms');
  CollectionReference<Map<String, dynamic>> get _bookingsCollection =>
      _firestore.collection('bookings');
  CollectionReference<Map<String, dynamic>> get _settingsCollection =>
      _firestore.collection('settings');
  CollectionReference<Map<String, dynamic>> get _usersCollection =>
      _firestore.collection('users');
  CollectionReference<Map<String, dynamic>> get _notificationsCollection =>
      _firestore.collection('notifications');
  CollectionReference<Map<String, dynamic>> get _amenitiesCollection =>
      _firestore.collection('amenities');

  DocumentReference<Map<String, dynamic>> _dayRef(String roomId, int day) =>
      _roomsCollection.doc(roomId).collection('days').doc(day.toString());

  static bool _holdsSlots(BookingStatus status) =>
      status == BookingStatus.pending || status == BookingStatus.confirmed;

  static bool _holdsStatusString(String? status) =>
      status == BookingStatus.pending.name ||
      status == BookingStatus.confirmed.name;

  static bool _isTerminalStatus(Object? status) =>
      status is String &&
      (status == BookingStatus.cancelled.name ||
          status == BookingStatus.rejected.name ||
          status == BookingStatus.completed.name ||
          status == BookingStatus.noShow.name);

  // ---- Settings ----
  Future<AppSettings> fetchAppSettings() async {
    final snapshot = await _settingsCollection.doc('app').get();
    return AppSettings.fromCloudMap(snapshot.data());
  }

  Future<void> upsertAppSettings(AppSettings settings) async {
    await _settingsCollection
        .doc('app')
        .set(settings.toCloudMap(), SetOptions(merge: true));
  }

  // ---- Fetchers ----
  Future<List<Room>> fetchRooms() async {
    final snapshot = await _roomsCollection.get();
    return snapshot.docs
        .map((doc) => Room.fromCloudMap(doc.id, doc.data()))
        .toList();
  }

  Future<List<Amenity>> fetchAmenities() async {
    final snapshot = await _amenitiesCollection.get();
    return snapshot.docs
        .map((doc) => Amenity.fromCloudMap(doc.id, doc.data()))
        .toList();
  }

  Future<List<AppUser>> fetchUsers() async {
    final snapshot = await _usersCollection.get();
    return _parseDocs(snapshot.docs, AppUser.fromCloudMap);
  }

  Future<List<Booking>> fetchBookings({String? roomId}) async {
    Query<Map<String, dynamic>> query = _bookingsCollection;
    if (roomId != null) {
      query = query.where('roomId', isEqualTo: roomId);
    }
    final snapshot = await query.get();
    return _parseDocs(snapshot.docs, Booking.fromCloudMap);
  }

  // ---- Upserts ----
  Future<void> upsertRoom(Room room) async {
    await _roomsCollection
        .doc(room.id)
        .set(room.toCloudMap(), SetOptions(merge: true));
  }

  Future<void> deleteRoom(String id) async {
    await _roomsCollection.doc(id).delete();
  }

  Future<void> upsertAmenity(Amenity amenity) async {
    await _amenitiesCollection
        .doc(amenity.id)
        .set(amenity.toCloudMap(), SetOptions(merge: true));
  }

  Future<void> upsertUser(AppUser user) async {
    await _usersCollection
        .doc(user.id)
        .set(user.toCloudMap(), SetOptions(merge: true));
  }

  Future<void> updateUserRole(String userId, String role) async {
    await _usersCollection.doc(userId).set({
      'role': role,
      'updatedAt': DateTime.now().toUtc(),
    }, SetOptions(merge: true));
  }

  Future<void> updateUserActive(String userId, bool isActive) async {
    await _usersCollection.doc(userId).set({
      'isActive': isActive,
      'updatedAt': DateTime.now().toUtc(),
    }, SetOptions(merge: true));
  }

  /// Creates a booking and claims its slots in the room-day document atomically.
  Future<void> createBookingWithConflictCheck(Booking booking) async {
    final slotDay = SlotDay.of(booking.startTime, booking.endTime);
    await _runSlotTransaction(
      bookingId: booking.id,
      rejectRevival: booking.status != BookingStatus.cancelled,
      newRoomId: booking.roomId,
      newDay: slotDay.day,
      newSlots: _holdsSlots(booking.status) ? slotDay.slots.toSet() : const {},
      writeBooking: (tx) {
        tx.set(
          _bookingsCollection.doc(booking.id),
          {
            ...booking.toCloudMap(),
            'day': slotDay.day,
            'slots': slotDay.slots,
          },
          SetOptions(merge: true),
        );
      },
    );
  }

  /// Moves/updates a booking, updating affected room-day documents atomically.
  Future<void> updateBookingWithConflictCheck(Booking booking) async {
    final slotDay = SlotDay.of(booking.startTime, booking.endTime);
    await _runSlotTransaction(
      bookingId: booking.id,
      rejectRevival: booking.status != BookingStatus.cancelled,
      newRoomId: booking.roomId,
      newDay: slotDay.day,
      newSlots: _holdsSlots(booking.status) ? slotDay.slots.toSet() : const {},
      writeBooking: (tx) {
        tx.set(
          _bookingsCollection.doc(booking.id),
          {
            ...booking.toCloudMap(),
            'day': slotDay.day,
            'slots': slotDay.slots,
          },
          SetOptions(merge: true),
        );
      },
    );
  }

  Future<void> updateBookingStatus(
    String bookingId,
    BookingStatus status, {
    bool? checkedIn,
    DateTime? updatedAt,
  }) async {
    final updates = <String, dynamic>{
      'status': status.name,
      'updatedAt': (updatedAt ?? DateTime.now()).toUtc(),
    };
    if (checkedIn != null) {
      updates['checkedIn'] = checkedIn;
    }

    await _runSlotTransaction(
      bookingId: bookingId,
      requireExisting: true,
      keepExistingSlotsIfHeld: _holdsSlots(status),
      skipIfStatusAlready: _isTerminalStatus(status.name) ? status.name : null,
      newSlots: const {},
      writeBooking: (tx) {
        tx.update(_bookingsCollection.doc(bookingId), updates);
      },
    );
  }

  /// Marks a confirmed booking as checked in.
  Future<void> checkInBooking(String bookingId, {DateTime? updatedAt}) async {
    await _bookingsCollection.doc(bookingId).update({
      'checkedIn': true,
      'updatedAt': (updatedAt ?? DateTime.now()).toUtc(),
    });
  }

  /// Deletes a booking and releases its slots. A booking that is already gone
  /// counts as deleted.
  Future<void> deleteBooking(String id) async {
    await _runSlotTransaction(
      bookingId: id,
      requireExisting: true,
      newSlots: const {},
      writeBooking: (tx) {
        tx.delete(_bookingsCollection.doc(id));
      },
    );
  }

  Future<void> _runSlotTransaction({
    required String bookingId,
    required void Function(Transaction tx) writeBooking,
    bool rejectRevival = false,
    bool requireExisting = false,
    bool keepExistingSlotsIfHeld = false,
    String? skipIfStatusAlready,
    String? newRoomId,
    int? newDay,
    Set<int> newSlots = const {},
  }) async {
    final bookingRef = _bookingsCollection.doc(bookingId);
    var unchangedRefusals = 0;

    for (var attempt = 1; attempt <= _maxTransactionAttempts; attempt++) {
      final readDayRefs = <({String roomId, int day}),
          ({DocumentReference<Map<String, dynamic>> ref, List<int>? taken})>{};
      var attemptOldRoomId = '';
      var attemptOldDay = 0;
      var attemptOldSlots = <int>{};
      var attemptNewRoomId = newRoomId;
      var attemptNewDay = newDay;
      var attemptNewSlots = newSlots;

      try {
        await _firestore.runTransaction((transaction) async {
          final bookingSnap = await transaction.get(bookingRef);
          if (requireExisting && !bookingSnap.exists) {
            return;
          }

          final data = bookingSnap.data();
          if (skipIfStatusAlready != null &&
              data?['status'] == skipIfStatusAlready) {
            return;
          }
          if (rejectRevival && _isTerminalStatus(data?['status'])) {
            throw BookingCancelledException();
          }

          final oldHeld = _extractHeldSlots(data);
          attemptOldRoomId = oldHeld.roomId;
          attemptOldDay = oldHeld.day;
          attemptOldSlots = oldHeld.slots;

          if (keepExistingSlotsIfHeld) {
            attemptNewRoomId = oldHeld.roomId;
            attemptNewDay = oldHeld.day;
            attemptNewSlots = oldHeld.slots;
          }

          final affectedKeys = <({String roomId, int day})>{
            if (attemptOldSlots.isNotEmpty)
              (roomId: attemptOldRoomId, day: attemptOldDay),
            if (attemptNewSlots.isNotEmpty &&
                attemptNewRoomId != null &&
                attemptNewDay != null)
              (roomId: attemptNewRoomId!, day: attemptNewDay!),
          };

          final dayWrites =
              <DocumentReference<Map<String, dynamic>>, List<int>>{};

          for (final key in affectedKeys) {
            final ref = _dayRef(key.roomId, key.day);
            final daySnap = await transaction.get(ref);
            final readList = _intList(daySnap.data()?['taken']);
            readDayRefs[key] = (ref: ref, taken: readList);

            final takenSet = readList?.toSet() ?? <int>{};
            final oldForDay =
                (attemptOldRoomId == key.roomId && attemptOldDay == key.day)
                    ? attemptOldSlots
                    : const <int>{};
            final newForDay =
                (attemptNewRoomId == key.roomId && attemptNewDay == key.day)
                    ? attemptNewSlots
                    : const <int>{};

            final rest = takenSet.difference(oldForDay);
            if (rest.intersection(newForDay).isNotEmpty) {
              throw BookingConflictException(
                roomAlreadyBookedMessage,
              );
            }

            final updated = rest.union(newForDay).toList()..sort();
            if (!_setEquals(oldForDay, newForDay)) {
              dayWrites[ref] = updated;
            }
          }

          writeBooking(transaction);
          for (final entry in dayWrites.entries) {
            transaction.set(entry.key, {
              'taken': entry.value,
              'lastBooking': bookingId,
            });
          }
        });
        return;
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;

        // The same booking may have been sent twice, so its own slots are not a conflict.
        final serverHeld = _extractHeldSlots(
          (await bookingRef.get(const GetOptions(source: Source.server)))
              .data(),
        );
        attemptOldRoomId = serverHeld.roomId;
        attemptOldDay = serverHeld.day;
        attemptOldSlots = serverHeld.slots;
        if (keepExistingSlotsIfHeld) {
          attemptNewRoomId = serverHeld.roomId;
          attemptNewDay = serverHeld.day;
          attemptNewSlots = serverHeld.slots;
        }

        var anyDayChanged = false;
        for (final entry in readDayRefs.entries) {
          final key = entry.key;
          final serverSnap = await entry.value.ref.get(
            const GetOptions(source: Source.server),
          );
          final serverList = _intList(serverSnap.data()?['taken']);
          final serverSet = serverList?.toSet() ?? <int>{};

          final oldForDay =
              (attemptOldRoomId == key.roomId && attemptOldDay == key.day)
                  ? attemptOldSlots
                  : const <int>{};
          final newForDay =
              (attemptNewRoomId == key.roomId && attemptNewDay == key.day)
                  ? attemptNewSlots
                  : const <int>{};

          if (serverSet
              .difference(oldForDay)
              .intersection(newForDay)
              .isNotEmpty) {
            throw BookingConflictException(
              roomAlreadyBookedMessage,
            );
          }

          if (!_listEquals(entry.value.taken, serverList)) {
            anyDayChanged = true;
          }
        }

        if (anyDayChanged) {
          if (attempt == _maxTransactionAttempts) {
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'aborted',
            );
          }
          final jitterMs = (50 + _random.nextInt(201)) * attempt;
          await _delay(Duration(milliseconds: jitterMs));
          continue;
        }

        unchangedRefusals++;
        if (unchangedRefusals >= 2 || attempt == _maxTransactionAttempts) {
          rethrow;
        }
      }
    }
  }

  static ({String roomId, int day, Set<int> slots}) _extractHeldSlots(
    Map<String, dynamic>? data,
  ) {
    if (data == null) {
      return (roomId: '', day: 0, slots: const {});
    }
    final rawStatus = data['status'];
    final status = rawStatus == null
        ? BookingStatus.pending.name
        : (rawStatus is String ? rawStatus : null);
    if (!_holdsStatusString(status)) {
      return (roomId: '', day: 0, slots: const {});
    }
    final roomId = data['roomId'];
    final day = data['day'];
    final slots = _intList(data['slots']);
    if (roomId is! String || day is! int || slots == null) {
      return (roomId: '', day: 0, slots: const {});
    }
    return (roomId: roomId, day: day, slots: slots.toSet());
  }

  static List<int>? _intList(Object? raw) {
    if (raw is! List) return null;
    return [
      for (final item in raw)
        if (item is num) item.toInt(),
    ];
  }

  static List<T> _parseDocs<T>(
    Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    T Function(String id, Map<String, dynamic> data) fromCloudMap,
  ) {
    final result = <T>[];
    for (final doc in docs) {
      try {
        result.add(fromCloudMap(doc.id, doc.data()));
      } catch (_) {
        debugPrint('Skipping unparseable document: ${doc.id}');
      }
    }
    return result;
  }

  static bool _setEquals(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

  static bool _listEquals(List<int>? a, List<int>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> sendNotification({
    required String id,
    required Map<String, dynamic> payload,
  }) async {
    await _notificationsCollection.doc(id).set(payload);
  }

  Stream<List<Booking>> listenToBookings({String? roomId}) {
    Query<Map<String, dynamic>> query = _bookingsCollection;
    if (roomId != null) {
      query = query.where('roomId', isEqualTo: roomId);
    }
    return query.snapshots().map(
          (snapshot) => _parseDocs(snapshot.docs, Booking.fromCloudMap),
        );
  }

  Stream<List<Room>> listenToRooms() {
    return _roomsCollection.snapshots().map(
          (snapshot) => snapshot.docs
              .map((doc) => Room.fromCloudMap(doc.id, doc.data()))
              .toList(),
        );
  }
}
