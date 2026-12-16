import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/features/ml/services/analytics_service.dart';

class _FakeLocalDatabase implements LocalDatabase {
  _FakeLocalDatabase({
    required this.rooms,
    required this.bookings,
  });

  final List<Room> rooms;
  final List<Booking> bookings;

  @override
  Future<List<Room>> getRooms() async => rooms;

  @override
  Future<List<Booking>> getBookings({
    String? roomId,
    String? userId,
    DateTime? from,
    DateTime? to,
  }) async =>
      bookings;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('utilization is a double clamped to 0..100', () async {
    final start = DateTime(2026, 1, 10, 10, 0);
    final end = DateTime(2026, 1, 10, 12, 0); // 120 minutes total

    final rooms = [
      Room(id: 'r1', name: 'Overbooked Room', capacity: 8, location: 'Floor 1'),
      Room(id: 'r2', name: 'Half Room', capacity: 4, location: 'Floor 2'),
      Room(id: 'r3', name: 'Empty Room', capacity: 6, location: 'Floor 3'),
    ];

    final bookings = [
      // Two 90-minute bookings inside the 120-minute window -> 150% -> clamped to 100.0
      Booking(
        id: 'b1',
        roomId: 'r1',
        userId: 'u1',
        startTime: DateTime(2026, 1, 10, 10, 1),
        endTime: DateTime(2026, 1, 10, 11, 31),
        status: BookingStatus.confirmed,
      ),
      Booking(
        id: 'b2',
        roomId: 'r1',
        userId: 'u2',
        startTime: DateTime(2026, 1, 10, 10, 15),
        endTime: DateTime(2026, 1, 10, 11, 45),
        status: BookingStatus.confirmed,
      ),
      // One 60-minute booking -> 50.0%
      Booking(
        id: 'b3',
        roomId: 'r2',
        userId: 'u1',
        startTime: DateTime(2026, 1, 10, 10, 30),
        endTime: DateTime(2026, 1, 10, 11, 30),
        status: BookingStatus.confirmed,
      ),
    ];

    final service = AnalyticsService(
      localDatabase: _FakeLocalDatabase(rooms: rooms, bookings: bookings),
    );

    final result = await service.getRoomUtilization(
      startDate: start,
      endDate: end,
    );

    expect(result['Overbooked Room'], isA<double>());
    expect(result['Overbooked Room'], 100.0);
    expect(result['Half Room'], isA<double>());
    expect(result['Half Room'], 50.0);
    expect(result['Empty Room'], isA<double>());
    expect(result['Empty Room'], 0.0);

    // Zero-length window returns 0.0 for all rooms.
    final zeroWindowResult = await service.getRoomUtilization(
      startDate: start,
      endDate: start,
    );
    expect(zeroWindowResult['Overbooked Room'], 0.0);
  });
}
