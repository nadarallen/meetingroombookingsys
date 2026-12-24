import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/rooms/presentation/viewmodels/room_map_view_model.dart';

import '../../helpers/test_helpers.dart';

void main() {
  final now = DateTime(2026, 6, 15, 9, 30);
  Booking at9(BookingStatus status, {String syncStatus = SyncStatus.synced}) =>
      aBooking(
        startTime: DateTime(2026, 6, 15, 9),
        status: status,
        syncStatus: syncStatus,
      );

  test('a live booking marks the room booked', () {
    expect(
        isRoomBookedNow('room-1', [at9(BookingStatus.confirmed)], now), isTrue);
    expect(isRoomBookedNow('room-2', [at9(BookingStatus.confirmed)], now),
        isFalse);
  });

  test('cancelled, rejected, missed and deleted bookings leave it free', () {
    final released = [
      at9(BookingStatus.cancelled),
      at9(BookingStatus.rejected),
      at9(BookingStatus.noShow),
      at9(BookingStatus.confirmed, syncStatus: SyncStatus.pendingDelete),
    ];
    expect(isRoomBookedNow('room-1', released, now), isFalse);
  });

  test('free rooms are green and booked rooms red', () {
    expect(roomMarkerHue(booked: false), BitmapDescriptor.hueGreen);
    expect(roomMarkerHue(booked: true), BitmapDescriptor.hueRed);
  });
}
