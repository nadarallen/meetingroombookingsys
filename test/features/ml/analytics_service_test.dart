import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/features/ml/services/analytics_service.dart';

import '../../helpers/site_time.dart';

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

  test(
      'predictNextWeekAvailability computes 7-day slots, peak hours, and confidence tiers',
      () async {
    final fixedNow = siteTime(2026, 6, 15, 9, 0);
    final todayNoon = siteTime(2026, 6, 15, 10, 0);
    final rooms = [
      Room(
        id: 'r1',
        name: 'Active Alpha',
        capacity: 8,
        location: 'Floor 1',
        isActive: true,
      ),
      Room(
        id: 'r2',
        name: 'Inactive Room',
        capacity: 4,
        location: 'Floor 2',
        isActive: false,
      ),
    ];

    // 105 bookings triggers the >100 confidence tier (0.9) and also populates today at 10:00.
    final bookings = List<Booking>.generate(105, (i) {
      if (i < 2) {
        return Booking(
          id: 'b-$i',
          roomId: 'r1',
          userId: 'u-1',
          startTime: todayNoon,
          endTime: todayNoon.add(const Duration(hours: 1)),
          status: BookingStatus.confirmed,
        );
      }
      final day = siteTime(2026, 6, 16, 14, 0);
      return Booking(
        id: 'b-$i',
        roomId: 'r1',
        userId: 'u-1',
        startTime: day,
        endTime: day.add(const Duration(hours: 1)),
        status: BookingStatus.confirmed,
      );
    });

    final service = AnalyticsService(
      localDatabase: _FakeLocalDatabase(rooms: rooms, bookings: bookings),
      clock: () => fixedNow,
    );
    final prediction = await service.predictNextWeekAvailability();

    expect(prediction.predictions, hasLength(7));
    expect(prediction.confidence, 0.9);
    expect(prediction.averageUtilization, 100.0);
    expect(prediction.predictions.first.peakHour, 10);
    expect(prediction.predictions.first.hourlyAvailability[10], -1);
    expect(prediction.predictions[2].peakHour, 12);
    expect(prediction.predictions[2].hourlyAvailability[9], 1);

    // Check intermediate confidence tiers and empty averageUtilization.
    final emptyPred = await AnalyticsService(
      localDatabase: _FakeLocalDatabase(rooms: const [], bookings: const []),
    ).predictNextWeekAvailability();
    expect(emptyPred.confidence, 0.2);
    expect(emptyPred.averageUtilization, 0.0);

    List<Booking> makeCount(int count) => List<Booking>.generate(
          count,
          (i) => Booking(
            id: 'c-$i',
            roomId: 'r1',
            userId: 'u-1',
            startTime: todayNoon,
            endTime: todayNoon.add(const Duration(hours: 1)),
          ),
        );

    expect(
      (await AnalyticsService(
        localDatabase:
            _FakeLocalDatabase(rooms: rooms, bookings: makeCount(15)),
      ).predictNextWeekAvailability())
          .confidence,
      0.4,
    );
    expect(
      (await AnalyticsService(
        localDatabase:
            _FakeLocalDatabase(rooms: rooms, bookings: makeCount(25)),
      ).predictNextWeekAvailability())
          .confidence,
      0.6,
    );
    expect(
      (await AnalyticsService(
        localDatabase:
            _FakeLocalDatabase(rooms: rooms, bookings: makeCount(55)),
      ).predictNextWeekAvailability())
          .confidence,
      0.75,
    );

    // Phone day (2026-06-15 20:00 UTC) differs from site day (2026-06-16 01:30 IST).
    final crossDayNow = DateTime.utc(2026, 6, 15, 20, 0);
    final siteDayBookingStart = siteTime(2026, 6, 16, 10, 0);
    final crossDayPred = await AnalyticsService(
      localDatabase: _FakeLocalDatabase(
        rooms: rooms,
        bookings: [
          Booking(
            id: 'cross-1',
            roomId: 'r1',
            userId: 'u-1',
            startTime: siteDayBookingStart,
            endTime: siteDayBookingStart.add(const Duration(hours: 1)),
            status: BookingStatus.confirmed,
          ),
        ],
      ),
      clock: () => crossDayNow,
    ).predictNextWeekAvailability();
    expect(crossDayPred.predictions.first.date, DateTime.utc(2026, 6, 16));
    expect(crossDayPred.predictions.first.hourlyAvailability[10], 0);
  });

  test('getPeakHoursHeatmap normalizes counts and returns empty when none',
      () async {
    final emptyHeatmap = await AnalyticsService(
      localDatabase: _FakeLocalDatabase(rooms: const [], bookings: const []),
    ).getPeakHoursHeatmap();
    expect(emptyHeatmap, isEmpty);

    final now = DateTime.now();
    final recent = now.subtract(const Duration(days: 5));
    final h10 = siteTime(recent.year, recent.month, recent.day, 10, 0);
    final h15 = siteTime(recent.year, recent.month, recent.day, 15, 0);
    final tooOld = now.subtract(const Duration(days: 120));

    final bookings = [
      Booking(
        id: 'b1',
        roomId: 'r1',
        userId: 'u1',
        startTime: h10,
        endTime: h10.add(const Duration(hours: 1)),
        status: BookingStatus.confirmed,
      ),
      Booking(
        id: 'b2',
        roomId: 'r1',
        userId: 'u1',
        startTime: h10,
        endTime: h10.add(const Duration(hours: 1)),
        status: BookingStatus.confirmed,
      ),
      Booking(
        id: 'b3',
        roomId: 'r1',
        userId: 'u1',
        startTime: h15,
        endTime: h15.add(const Duration(hours: 1)),
        status: BookingStatus.confirmed,
      ),
      Booking(
        id: 'b4',
        roomId: 'r1',
        userId: 'u1',
        startTime: h15,
        endTime: h15.add(const Duration(hours: 1)),
        status: BookingStatus.cancelled,
      ),
      Booking(
        id: 'b5',
        roomId: 'r1',
        userId: 'u1',
        startTime: tooOld,
        endTime: tooOld.add(const Duration(hours: 1)),
        status: BookingStatus.confirmed,
      ),
    ];

    final heatmap = await AnalyticsService(
      localDatabase: _FakeLocalDatabase(rooms: const [], bookings: bookings),
    ).getPeakHoursHeatmap();

    expect(heatmap[10], 1.0);
    expect(heatmap[15], 0.5);
    expect(heatmap.length, 2);
  });

  test(
      'predictPeakHours classifies HIGH, MEDIUM, and LOW confidence sorted descending',
      () async {
    final emptyPredictions = await AnalyticsService(
      localDatabase: _FakeLocalDatabase(rooms: const [], bookings: const []),
    ).predictPeakHours();
    expect(emptyPredictions, isEmpty);

    final now = DateTime.now();
    final recent = now.subtract(const Duration(days: 2));
    final h9 = siteTime(recent.year, recent.month, recent.day, 9, 0);
    final h13 = siteTime(recent.year, recent.month, recent.day, 13, 0);
    final h16 = siteTime(recent.year, recent.month, recent.day, 16, 0);

    final bookings = <Booking>[
      // 150 bookings at 09:00 -> 5.0/day -> HIGH
      for (var i = 0; i < 150; i++)
        Booking(
          id: 'h-$i',
          roomId: 'r1',
          userId: 'u1',
          startTime: h9,
          endTime: h9.add(const Duration(hours: 1)),
          status: BookingStatus.confirmed,
        ),
      // 60 bookings at 13:00 -> 2.0/day -> MEDIUM
      for (var i = 0; i < 60; i++)
        Booking(
          id: 'm-$i',
          roomId: 'r1',
          userId: 'u1',
          startTime: h13,
          endTime: h13.add(const Duration(hours: 1)),
          status: BookingStatus.confirmed,
        ),
      // 15 bookings at 16:00 -> 0.5/day -> LOW
      for (var i = 0; i < 15; i++)
        Booking(
          id: 'l-$i',
          roomId: 'r1',
          userId: 'u1',
          startTime: h16,
          endTime: h16.add(const Duration(hours: 1)),
          status: BookingStatus.confirmed,
        ),
    ];

    final predictions = await AnalyticsService(
      localDatabase: _FakeLocalDatabase(rooms: const [], bookings: bookings),
    ).predictPeakHours();

    expect(predictions.map((p) => p.hour), [9, 13, 16]);
    expect(predictions[0].confidence, 'HIGH');
    expect(predictions[0].expectedBookings, 5.0);
    expect(predictions[1].confidence, 'MEDIUM');
    expect(predictions[1].expectedBookings, 2.0);
    expect(predictions[2].confidence, 'LOW');
    expect(predictions[2].expectedBookings, 0.5);
  });

  test('getPeakHoursHeatmap buckets bookings by site hour', () async {
    final start = siteTime(2026, 6, 1, 18, 0); // 12:30 UTC
    final heatmap = await AnalyticsService(
      localDatabase: _FakeLocalDatabase(
        rooms: const [],
        bookings: [
          Booking(
            id: 'b-site',
            roomId: 'r1',
            userId: 'u1',
            startTime: start,
            endTime: start.add(const Duration(hours: 1)),
            status: BookingStatus.confirmed,
          ),
        ],
      ),
      clock: () => siteTime(2026, 6, 10, 12, 0),
    ).getPeakHoursHeatmap();

    expect(heatmap.keys, contains(18));
    expect(heatmap.keys, isNot(contains(12)));
  });
}
