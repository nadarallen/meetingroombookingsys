import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/ml/services/recommendation_service.dart';

import '../../helpers/site_time.dart';
import '../../helpers/test_helpers.dart';

void main() {
  late LocalDatabase localDb;
  late RecommendationService service;

  setUp(() {
    localDb = testLocalDatabase();
    service = RecommendationService(localDatabase: localDb);
  });

  tearDown(() async {
    await localDb.close();
  });

  group('RecommendationService', () {
    test('returns empty list when user has no confirmed past bookings',
        () async {
      await localDb.upsertRoom(aRoom(id: 'r-1'));
      await localDb.upsertUser(anAppUser(id: 'u-1'));
      // Cancelled past booking and future confirmed booking should both be ignored.
      await localDb.upsertBookings([
        aBooking(
          id: 'b-cancelled',
          roomId: 'r-1',
          userId: 'u-1',
          startTime: DateTime.now().subtract(const Duration(days: 2)),
          endTime: DateTime.now().subtract(const Duration(days: 2, hours: -1)),
          status: BookingStatus.cancelled,
        ),
        aBooking(
          id: 'b-future',
          roomId: 'r-1',
          userId: 'u-1',
          startTime: DateTime.now().add(const Duration(days: 2)),
          endTime: DateTime.now().add(const Duration(days: 2, hours: 1)),
          status: BookingStatus.confirmed,
        ),
      ]);

      final results = await service.getRecommendedRooms('u-1');
      expect(results, isEmpty);
    });

    test('ranks preferred active rooms with coordinates and caps at top 3',
        () async {
      await localDb.upsertUser(anAppUser(id: 'u-1'));
      await localDb.upsertRooms([
        aRoom(
          id: 'r-fav',
          name: 'Favorite Room',
          capacity: 6,
          location: 'Floor 2',
          latitude: 14.6,
          longitude: 120.98,
        ),
        aRoom(
          id: 'r-2',
          name: 'Second Room',
          capacity: 8,
          location: 'Floor 3',
          latitude: 14.6,
          longitude: 120.99,
        ),
        aRoom(
          id: 'r-3',
          name: 'Third Room',
          capacity: 12,
          location: 'Floor 4',
          latitude: 14.61,
          longitude: 120.99,
        ),
        aRoom(
          id: 'r-4',
          name: 'Fourth Room',
          capacity: 30,
          location: 'Floor 5',
          latitude: 14.62,
          longitude: 120.99,
        ),
        aRoom(
          id: 'r-inactive',
          name: 'Closed Room',
          isActive: false,
          latitude: 14.6,
          longitude: 120.98,
        ),
        aRoom(
          id: 'r-nocoord',
          name: 'No GPS Room',
          latitude: null,
          longitude: null,
        ),
      ]);

      final past1 = DateTime.now().subtract(const Duration(days: 3));
      final past2 = DateTime.now().subtract(const Duration(days: 2));
      await localDb.upsertBookings([
        aBooking(
          id: 'b-1',
          roomId: 'r-fav',
          userId: 'u-1',
          startTime: past1,
          endTime: past1.add(const Duration(minutes: 90)),
          status: BookingStatus.confirmed,
        ),
        aBooking(
          id: 'b-2',
          roomId: 'r-fav',
          userId: 'u-1',
          startTime: past2,
          endTime: past2.add(const Duration(minutes: 90)),
          status: BookingStatus.confirmed,
        ),
        aBooking(
          id: 'b-3',
          roomId: 'r-2',
          userId: 'u-1',
          startTime: past2.subtract(const Duration(hours: 3)),
          endTime: past2.subtract(const Duration(hours: 2)),
          status: BookingStatus.confirmed,
        ),
      ]);

      final recommendations = await service.getRecommendedRooms('u-1');

      expect(recommendations, hasLength(3));
      expect(recommendations.first.room.id, 'r-fav');
      expect(
          recommendations.first.score, greaterThan(recommendations[1].score));
      expect(
        recommendations.map((r) => r.room.id),
        isNot(contains('r-inactive')),
      );
      expect(
        recommendations.map((r) => r.room.id),
        isNot(contains('r-nocoord')),
      );
      expect(
        recommendations.first.reasons,
        contains(contains('You\'ve booked this room 2 times')),
      );
    });

    test('matches preferred hour in site time regardless of phone timezone',
        () async {
      await localDb.upsertRooms([
        aRoom(
          id: 'r-evening',
          name: 'Evening Room',
          capacity: 6,
          latitude: 14.6,
          longitude: 120.98,
        ),
        aRoom(
          id: 'r-morning',
          name: 'Morning Room',
          capacity: 6,
          latitude: 14.6,
          longitude: 120.98,
        ),
      ]);

      final eveningStart = siteTime(2026, 6, 1, 18, 0);
      final morningStart = siteTime(2026, 6, 2, 10, 0);
      await localDb.upsertBookings([
        aBooking(
          id: 'b-ev',
          roomId: 'r-evening',
          userId: 'u-site',
          startTime: eveningStart,
          endTime: eveningStart.add(const Duration(minutes: 60)),
          status: BookingStatus.confirmed,
        ),
        aBooking(
          id: 'b-mo',
          roomId: 'r-morning',
          userId: 'u-site',
          startTime: morningStart,
          endTime: morningStart.add(const Duration(minutes: 60)),
          status: BookingStatus.confirmed,
        ),
      ]);

      final recs = await service.getRecommendedRooms(
        'u-site',
        now: siteTime(2026, 6, 3, 18, 15),
      );

      expect(recs, hasLength(2));
      expect(recs.first.room.id, 'r-evening');
    });
  });
}
