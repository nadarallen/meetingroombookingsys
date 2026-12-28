import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/features/ml/services/noshow_predictor.dart';

import '../../helpers/site_time.dart';
import '../../helpers/test_helpers.dart';

DateTime _nextWeekdayAt({
  required int weekday,
  required int hour,
  required int minDaysAhead,
}) {
  final base = DateTime.now().add(Duration(days: minDaysAhead));
  var candidate = DateTime.utc(base.year, base.month, base.day);
  while (candidate.weekday != weekday) {
    candidate = candidate.add(const Duration(days: 1));
  }
  return siteTime(candidate.year, candidate.month, candidate.day, hour, 0);
}

void main() {
  late LocalDatabase localDb;
  late NoShowPredictor predictor;

  setUp(() {
    localDb = testLocalDatabase();
    predictor = NoShowPredictor(localDatabase: localDb);
  });

  tearDown(() async {
    await localDb.close();
  });

  group('NoShowPredictor', () {
    test('returns default medium risk 50 when user is missing (empty history)',
        () async {
      final booking = aBooking(userId: 'unknown-user');

      final risk = await predictor.predictRisk(booking);

      expect(risk.riskScore, 50);
      expect(risk.riskLevel, 'MEDIUM');
      expect(risk.factors, ['User information not available']);
      expect(risk.recommendation, 'Use standard reminders');
    });

    test('computes deterministic low risk for clean history and morning slot',
        () async {
      await localDb.upsertRoom(aRoom(id: 'r-1'));
      await localDb.upsertUser(anAppUser(id: 'u-low'));

      // Wednesday 10:00, 10-16h from now? Use a Wednesday > 10 days? No, use 12h
      // or use a Wednesday > 7 days for deterministic 20 + 0 + 0 + 0 = 20.
      final wedMorning = _nextWeekdayAt(
        weekday: DateTime.wednesday,
        hour: 10,
        minDaysAhead: 10,
      );
      final risk = await predictor.predictRisk(
        aBooking(
          id: 'b-low',
          roomId: 'r-1',
          userId: 'u-low',
          startTime: wedMorning,
          endTime: wedMorning.add(const Duration(hours: 1)),
        ),
      );

      // 0 (no past history) + 20 (>7d advance) + 0 (9..11h) + 0 (Wed) + 0 (60m)
      expect(risk.riskScore, 20);
      expect(risk.riskLevel, 'VERY LOW');
      expect(risk.isHighRisk, isFalse);
      expect(predictor.isHighRisk(risk.riskScore), isFalse);
    });

    test(
        'computes deterministic high risk 100 for historical no-shows + Friday evening long meeting',
        () async {
      await localDb.upsertRoom(aRoom(id: 'r-1'));
      await localDb.upsertUser(anAppUser(id: 'u-high'));
      final past = DateTime.now().subtract(const Duration(days: 5));
      await localDb.upsertBooking(
        aBooking(
          id: 'b-past-noshow',
          roomId: 'r-1',
          userId: 'u-high',
          startTime: past,
          endTime: past.add(const Duration(hours: 1)),
          status: BookingStatus.confirmed,
          metadata: const {'checkedIn': false},
        ),
      );

      final fridayEvening = _nextWeekdayAt(
        weekday: DateTime.friday,
        hour: 18,
        minDaysAhead: 10,
      );
      final risk = await predictor.predictRisk(
        aBooking(
          id: 'b-high',
          roomId: 'r-1',
          userId: 'u-high',
          startTime: fridayEvening,
          endTime: fridayEvening.add(const Duration(hours: 4)),
        ),
      );

      // 40 (100% past no-show) + 20 (>7d) + 15 (>=17h) + 15 (Friday) + 10 (>3h) = 100
      expect(risk.riskScore, 100);
      expect(risk.riskLevel, 'HIGH');
      expect(risk.isHighRisk, isTrue);
      expect(risk.factors, contains(contains('High historical no-show rate')));
      expect(risk.factors, contains('Friday booking'));
      expect(risk.factors, contains('Late day time slot'));
    });

    test('counts noShow status as no-show and completed status as attended',
        () async {
      await localDb.upsertRoom(aRoom(id: 'r-1'));
      await localDb.upsertUser(anAppUser(id: 'u-mix'));
      final past = DateTime.now().subtract(const Duration(days: 4));
      await localDb.upsertBookings([
        aBooking(
          id: 'b-done',
          roomId: 'r-1',
          userId: 'u-mix',
          startTime: past,
          endTime: past.add(const Duration(hours: 1)),
          status: BookingStatus.completed,
          checkedIn: true,
        ),
        aBooking(
          id: 'b-missed',
          roomId: 'r-1',
          userId: 'u-mix',
          startTime: past.add(const Duration(hours: 2)),
          endTime: past.add(const Duration(hours: 3)),
          status: BookingStatus.noShow,
          checkedIn: false,
        ),
      ]);

      final wedMorning = _nextWeekdayAt(
        weekday: DateTime.wednesday,
        hour: 10,
        minDaysAhead: 10,
      );
      final risk = await predictor.predictRisk(
        aBooking(
          id: 'b-next',
          roomId: 'r-1',
          userId: 'u-mix',
          startTime: wedMorning,
          endTime: wedMorning.add(const Duration(hours: 1)),
        ),
      );
      // 50% no-show rate -> 20 pts + 20 (>7d) = 40
      expect(risk.riskScore, 40);
      expect(risk.factors, contains(contains('50.0%')));
    });

    test('evaluates hour and weekday in site time regardless of phone timezone',
        () async {
      await localDb.upsertUser(anAppUser(id: 'u-site'));
      // 2026-06-05 is a Friday; 18:00 site time (+05:30) is 12:30 UTC.
      final start = siteTime(2026, 6, 5, 18, 0);
      final risk = await predictor.predictRisk(
        aBooking(
          id: 'b-site',
          userId: 'u-site',
          startTime: start,
          endTime: start.add(const Duration(hours: 1)),
        ),
        now: siteTime(2026, 6, 4, 18, 0),
      );

      expect(risk.factors, contains('Late day time slot'));
      expect(risk.factors, contains('Friday booking'));
    });
  });
}
