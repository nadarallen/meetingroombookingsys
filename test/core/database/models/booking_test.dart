import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';

import '../../../helpers/test_helpers.dart';

void main() {
  group('Booking', () {
    test('toLocalMap and fromLocalMap round-trip', () {
      final original = aBooking(
        status: BookingStatus.confirmed,
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.update,
        syncAttempts: 2,
        lastSyncError: 'unavailable',
        noShowRiskScore: 42,
        checkedIn: true,
        metadata: const {'team': 'platform', 'count': 4},
      );

      final roundTripped = Booking.fromLocalMap(original.toLocalMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.roomId, original.roomId);
      expect(roundTripped.userId, original.userId);
      expect(
        roundTripped.startTime.millisecondsSinceEpoch,
        original.startTime.millisecondsSinceEpoch,
      );
      expect(
        roundTripped.endTime.millisecondsSinceEpoch,
        original.endTime.millisecondsSinceEpoch,
      );
      expect(roundTripped.status, BookingStatus.confirmed);
      expect(roundTripped.title, original.title);
      expect(roundTripped.notes, original.notes);
      expect(roundTripped.metadata, original.metadata);
      expect(roundTripped.syncStatus, SyncStatus.pendingUp);
      expect(roundTripped.pendingOp, PendingOp.update);
      expect(roundTripped.syncAttempts, 2);
      expect(roundTripped.lastSyncError, 'unavailable');
      expect(roundTripped.noShowRiskScore, 42);
      expect(roundTripped.checkedIn, isTrue);

      final cleared = roundTripped.copyWith(
        syncStatus: SyncStatus.synced,
        clearPendingOp: true,
        syncAttempts: 0,
        clearLastSyncError: true,
      );
      expect(cleared.pendingOp, isNull);
      expect(cleared.syncAttempts, 0);
      expect(cleared.lastSyncError, isNull);
    });

    test('toCloudMap and fromCloudMap round-trip', () {
      final original = aBooking(
        status: BookingStatus.cancelled,
        noShowRiskScore: 15,
        checkedIn: false,
      );

      final roundTripped =
          Booking.fromCloudMap(original.id, original.toCloudMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.roomId, original.roomId);
      expect(roundTripped.userId, original.userId);
      expect(
        roundTripped.startTime.millisecondsSinceEpoch,
        original.startTime.millisecondsSinceEpoch,
      );
      expect(
        roundTripped.endTime.millisecondsSinceEpoch,
        original.endTime.millisecondsSinceEpoch,
      );
      expect(roundTripped.status, BookingStatus.cancelled);
      expect(roundTripped.noShowRiskScore, 15);
      expect(roundTripped.checkedIn, isFalse);
    });

    test('missing optional fields default', () {
      final local = Booking.fromLocalMap({
        'id': 'b-1',
        'room_id': 'r-1',
        'user_id': 'u-1',
        'start_time': 1700000000000,
        'end_time': 1700003600000,
        'status': 'confirmed',
        'created_at': 1700000000000,
        'updated_at': 1700000000000,
        'metadata': 'not-valid-json',
      });

      expect(local.title, isNull);
      expect(local.notes, isNull);
      expect(local.metadata, isEmpty);
      expect(local.syncStatus, SyncStatus.synced);
      expect(local.noShowRiskScore, isNull);
      expect(local.checkedIn, isFalse);

      final cloud = Booking.fromCloudMap('b-2', {
        'roomId': 'r-1',
        'userId': 'u-1',
        'startTime': 1700000000000,
        'endTime': 1700003600000,
      });

      expect(cloud.status, BookingStatus.pending);
      expect(cloud.metadata, isEmpty);
      expect(cloud.syncStatus, SyncStatus.synced);
      expect(cloud.checkedIn, isNull);
    });

    test('status enum parsing handles valid values and falls back to pending',
        () {
      expect(bookingStatusFromString('pending'), BookingStatus.pending);
      expect(bookingStatusFromString('confirmed'), BookingStatus.confirmed);
      expect(bookingStatusFromString('rejected'), BookingStatus.rejected);
      expect(bookingStatusFromString('cancelled'), BookingStatus.cancelled);
      expect(bookingStatusFromString('completed'), BookingStatus.completed);
      expect(bookingStatusFromString('noShow'), BookingStatus.noShow);
      expect(bookingStatusFromString('unknown'), BookingStatus.pending);
    });
  });

  test('fromCloudMap keeps times stored as Firestore Timestamps', () {
    final start = DateTime.utc(2030, 5, 6, 9, 30);
    final end = DateTime.utc(2030, 5, 6, 10, 30);
    final cloud = aBooking().toCloudMap()
      ..['startTime'] = Timestamp.fromDate(start)
      ..['endTime'] = Timestamp.fromDate(end)
      ..['createdAt'] = Timestamp.fromDate(start)
      ..['updatedAt'] = Timestamp.fromDate(end);
    final booking = Booking.fromCloudMap('bk-ts', cloud);
    expect(booking.startTime.toUtc(), start);
    expect(booking.endTime.toUtc(), end);
    expect(booking.createdAt.toUtc(), start);
    expect(booking.updatedAt.toUtc(), end);
  });
}
