import 'package:cloud_firestore/cloud_firestore.dart';

import 'models/amenity.dart';
import 'models/app_settings.dart';
import 'models/app_user.dart';
import 'models/booking.dart';
import 'models/room.dart';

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

class SlotLockSpec {
  const SlotLockSpec({
    required this.id,
    required this.slotStart,
  });

  final String id;
  final DateTime slotStart;
}

class FirestoreService {
  FirestoreService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  static const int defaultSlotMinutes = 15;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _roomsCollection =>
      _firestore.collection('rooms');
  CollectionReference<Map<String, dynamic>> get _bookingsCollection =>
      _firestore.collection('bookings');
  CollectionReference<Map<String, dynamic>> get _slotLocksCollection =>
      _firestore.collection('slotLocks');
  CollectionReference<Map<String, dynamic>> get _settingsCollection =>
      _firestore.collection('settings');
  CollectionReference<Map<String, dynamic>> get _usersCollection =>
      _firestore.collection('users');
  CollectionReference<Map<String, dynamic>> get _notificationsCollection =>
      _firestore.collection('notifications');
  CollectionReference<Map<String, dynamic>> get _amenitiesCollection =>
      _firestore.collection('amenities');

  static String slotLockId(String roomId, DateTime slotStart) {
    final utc = slotStart.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${utc.year}${two(utc.month)}${two(utc.day)}'
        '${two(utc.hour)}${two(utc.minute)}';
    return '${roomId}_$stamp';
  }

  static List<SlotLockSpec> slotLocksForRange(
    String roomId,
    DateTime startTime,
    DateTime endTime, {
    int slotMinutes = defaultSlotMinutes,
  }) {
    final startUtc = startTime.toUtc();
    final endUtc = endTime.toUtc();
    if (!endUtc.isAfter(startUtc)) return const [];

    final alignedMinute = (startUtc.minute ~/ slotMinutes) * slotMinutes;
    var cursor = DateTime.utc(
      startUtc.year,
      startUtc.month,
      startUtc.day,
      startUtc.hour,
      alignedMinute,
    );

    final slots = <SlotLockSpec>[];
    while (cursor.isBefore(endUtc)) {
      slots.add(
        SlotLockSpec(
          id: slotLockId(roomId, cursor),
          slotStart: cursor,
        ),
      );
      cursor = cursor.add(Duration(minutes: slotMinutes));
    }
    return slots;
  }

  static bool _holdsSlots(BookingStatus status) =>
      status == BookingStatus.pending || status == BookingStatus.confirmed;

  static bool _isTerminalStatus(String? status) =>
      status == BookingStatus.cancelled.name ||
      status == BookingStatus.rejected.name ||
      status == BookingStatus.completed.name ||
      status == BookingStatus.noShow.name;

  static bool _blocksOtherBookings(String? status) =>
      status != BookingStatus.cancelled.name &&
      status != BookingStatus.rejected.name &&
      status != BookingStatus.noShow.name;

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
    return snapshot.docs
        .map((doc) => AppUser.fromCloudMap(doc.id, doc.data()))
        .toList();
  }

  Future<List<Booking>> fetchBookings({String? roomId}) async {
    Query<Map<String, dynamic>> query = _bookingsCollection;
    if (roomId != null) {
      query = query.where('roomId', isEqualTo: roomId);
    }
    final snapshot = await query.get();
    return snapshot.docs
        .map((doc) => Booking.fromCloudMap(doc.id, doc.data()))
        .toList();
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

  Future<void> upsertBooking(Booking booking) async {
    await _bookingsCollection
        .doc(booking.id)
        .set(booking.toCloudMap(), SetOptions(merge: true));
  }

  /// Creates a booking and takes its 15-minute slot locks in one transaction.
  Future<void> createBookingWithConflictCheck(Booking booking) async {
    final bookingRef = _bookingsCollection.doc(booking.id);
    final desiredSlots = _holdsSlots(booking.status)
        ? slotLocksForRange(booking.roomId, booking.startTime, booking.endTime)
        : const <SlotLockSpec>[];

    await _firestore.runTransaction((transaction) async {
      final overlappingQuery = _bookingsCollection
          .where('roomId', isEqualTo: booking.roomId)
          .where('startTime', isLessThan: booking.endTime.toUtc())
          .where('endTime', isGreaterThan: booking.startTime.toUtc());

      final overlappingSnapshot = await overlappingQuery.get();
      final hasConflict = overlappingSnapshot.docs.any(
        (doc) =>
            doc.id != booking.id &&
            _blocksOtherBookings(doc['status'] as String?),
      );
      if (hasConflict) {
        throw BookingConflictException(
            'Room already booked for the selected slot.');
      }

      await _rejectRevival(transaction, bookingRef, booking);

      final locksToCreate = <SlotLockSpec>[];
      for (final slot in desiredSlots) {
        final lockSnap =
            await transaction.get(_slotLocksCollection.doc(slot.id));
        if (lockSnap.exists) {
          if (lockSnap.data()?['bookingId'] != booking.id) {
            throw BookingConflictException(
                'Room already booked for the selected slot.');
          }
        } else {
          locksToCreate.add(slot);
        }
      }

      transaction.set(
          bookingRef, booking.toCloudMap(), SetOptions(merge: true));
      final nowUtc = DateTime.now().toUtc();
      for (final slot in locksToCreate) {
        transaction.set(_slotLocksCollection.doc(slot.id), {
          'bookingId': booking.id,
          'roomId': booking.roomId,
          'userId': booking.userId,
          'slotStart': slot.slotStart.toUtc(),
          'createdAt': nowUtc,
        });
      }
    });
  }

  /// Moves/updates a booking, releasing removed locks and taking added locks
  /// atomically in one transaction.
  Future<void> updateBookingWithConflictCheck(Booking booking) async {
    final bookingRef = _bookingsCollection.doc(booking.id);
    final newSlots = _holdsSlots(booking.status)
        ? slotLocksForRange(booking.roomId, booking.startTime, booking.endTime)
        : const <SlotLockSpec>[];
    final newSlotIds = {for (final slot in newSlots) slot.id};

    await _firestore.runTransaction((transaction) async {
      final overlappingQuery = _bookingsCollection
          .where('roomId', isEqualTo: booking.roomId)
          .where('startTime', isLessThan: booking.endTime.toUtc())
          .where('endTime', isGreaterThan: booking.startTime.toUtc());

      final overlappingSnapshot = await overlappingQuery.get();
      final hasConflict = overlappingSnapshot.docs.any(
        (doc) =>
            doc.id != booking.id &&
            _blocksOtherBookings(doc['status'] as String?),
      );
      if (hasConflict) {
        throw BookingConflictException(
            'Room already booked for the selected slot.');
      }

      final currentSnap = await transaction.get(bookingRef);
      if (booking.status != BookingStatus.cancelled &&
          _isTerminalStatus(currentSnap.data()?['status'] as String?)) {
        throw BookingCancelledException();
      }

      final oldData = currentSnap.data();
      final oldSlots = (currentSnap.exists &&
              oldData != null &&
              oldData['roomId'] is String &&
              oldData['startTime'] != null &&
              oldData['endTime'] != null)
          ? slotLocksForRange(
              oldData['roomId'] as String,
              Booking.fromCloudMap(booking.id, oldData).startTime,
              Booking.fromCloudMap(booking.id, oldData).endTime,
            )
          : const <SlotLockSpec>[];

      final locksToDelete = <DocumentReference<Map<String, dynamic>>>[];
      for (final oldSlot in oldSlots) {
        if (newSlotIds.contains(oldSlot.id)) continue;
        final oldRef = _slotLocksCollection.doc(oldSlot.id);
        final oldLockSnap = await transaction.get(oldRef);
        if (oldLockSnap.exists &&
            oldLockSnap.data()?['bookingId'] == booking.id) {
          locksToDelete.add(oldRef);
        }
      }

      final locksToCreate = <SlotLockSpec>[];
      for (final slot in newSlots) {
        final lockSnap =
            await transaction.get(_slotLocksCollection.doc(slot.id));
        if (lockSnap.exists) {
          if (lockSnap.data()?['bookingId'] != booking.id) {
            throw BookingConflictException(
                'Room already booked for the selected slot.');
          }
        } else {
          locksToCreate.add(slot);
        }
      }

      transaction.set(
          bookingRef, booking.toCloudMap(), SetOptions(merge: true));
      for (final oldRef in locksToDelete) {
        transaction.delete(oldRef);
      }
      final nowUtc = DateTime.now().toUtc();
      for (final slot in locksToCreate) {
        transaction.set(_slotLocksCollection.doc(slot.id), {
          'bookingId': booking.id,
          'roomId': booking.roomId,
          'userId': booking.userId,
          'slotStart': slot.slotStart.toUtc(),
          'createdAt': nowUtc,
        });
      }
    });
  }

  Future<void> _rejectRevival(
    Transaction transaction,
    DocumentReference<Map<String, dynamic>> ref,
    Booking booking,
  ) async {
    if (booking.status == BookingStatus.cancelled) return;
    final current = await transaction.get(ref);
    if (_isTerminalStatus(current.data()?['status'] as String?)) {
      throw BookingCancelledException();
    }
  }

  Future<void> updateBookingStatus(
    String bookingId,
    BookingStatus status, {
    bool? checkedIn,
    DateTime? updatedAt,
  }) async {
    final bookingRef = _bookingsCollection.doc(bookingId);
    final releaseLocks = !_holdsSlots(status);

    await _firestore.runTransaction((transaction) async {
      final snap = await transaction.get(bookingRef);
      final data = snap.data();

      final locksToDelete = <DocumentReference<Map<String, dynamic>>>[];
      if (releaseLocks &&
          snap.exists &&
          data != null &&
          data['roomId'] is String &&
          data['startTime'] != null &&
          data['endTime'] != null) {
        final existing = Booking.fromCloudMap(bookingId, data);
        for (final slot in slotLocksForRange(
            existing.roomId, existing.startTime, existing.endTime)) {
          final lockRef = _slotLocksCollection.doc(slot.id);
          final lockSnap = await transaction.get(lockRef);
          if (lockSnap.exists && lockSnap.data()?['bookingId'] == bookingId) {
            locksToDelete.add(lockRef);
          }
        }
      }

      final updates = <String, dynamic>{
        'status': status.name,
        'updatedAt': (updatedAt ?? DateTime.now()).toUtc(),
      };
      if (checkedIn != null) {
        updates['checkedIn'] = checkedIn;
      }

      if (!snap.exists) {
        if (status == BookingStatus.cancelled) {
          // Cloud doc is absent; avoid writing a partial 'cancelled' document.
          return;
        }
        transaction.set(bookingRef, updates, SetOptions(merge: true));
      } else {
        transaction.update(bookingRef, updates);
      }
      for (final lockRef in locksToDelete) {
        transaction.delete(lockRef);
      }
    });
  }

  /// Marks a confirmed booking as checked in.
  Future<void> checkInBooking(String bookingId, {DateTime? updatedAt}) async {
    await _bookingsCollection.doc(bookingId).update({
      'checkedIn': true,
      'updatedAt': (updatedAt ?? DateTime.now()).toUtc(),
    });
  }

  /// Deletes a booking and any associated slot locks. A booking that is already
  /// gone counts as deleted.
  Future<void> deleteBooking(String id) async {
    final ref = _bookingsCollection.doc(id);
    try {
      final existingSnap = await ref.get();
      await ref.delete();
      final data = existingSnap.data();
      if (existingSnap.exists &&
          data != null &&
          data['roomId'] is String &&
          data['startTime'] != null &&
          data['endTime'] != null) {
        final existing = Booking.fromCloudMap(id, data);
        await _deleteSlotLocksForBooking(existing);
      }
    } on FirebaseException catch (e) {
      if (e.code == 'not-found') return;
      // The owner rule reads the document, so a missing one is denied.
      if (e.code != 'permission-denied') rethrow;
      final current = await ref.get(const GetOptions(source: Source.server));
      if (current.exists) rethrow;
    }
  }

  Future<void> _deleteSlotLocksForBooking(Booking booking) async {
    final slots =
        slotLocksForRange(booking.roomId, booking.startTime, booking.endTime);
    if (slots.isEmpty) return;
    final batch = _firestore.batch();
    var hasDeletes = false;
    for (final slot in slots) {
      final lockRef = _slotLocksCollection.doc(slot.id);
      final lockSnap = await lockRef.get();
      if (lockSnap.exists && lockSnap.data()?['bookingId'] == booking.id) {
        batch.delete(lockRef);
        hasDeletes = true;
      }
    }
    if (hasDeletes) {
      await batch.commit();
    }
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
          (snapshot) => snapshot.docs
              .map((doc) => Booking.fromCloudMap(doc.id, doc.data()))
              .toList(),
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
