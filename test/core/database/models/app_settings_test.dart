import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';

void main() {
  group('AppSettings', () {
    test('defaults match contract values', () {
      final settings = AppSettings.defaults();
      expect(settings.businessStartHour, 8);
      expect(settings.businessEndHour, 20);
      expect(settings.maxBookingMinutes, 240);
      expect(settings.bookingHorizonDays, 30);
      expect(settings.confirmationMode, ConfirmationMode.autoConfirmCheckIn);
      expect(settings.checkInWindowMinutes, 15);
      expect(settings.reminderMinutesBefore, 15);
    });

    test('fromCloudMap(null) returns defaults and unknown mode falls back', () {
      expect(
        AppSettings.fromCloudMap(null).confirmationMode,
        ConfirmationMode.autoConfirmCheckIn,
      );
      expect(
        AppSettings.fromCloudMap({'confirmationMode': 'invalid'})
            .confirmationMode,
        ConfirmationMode.autoConfirmCheckIn,
      );
    });

    test('toCloudMap and fromCloudMap round-trip with Firestore Timestamp', () {
      final updatedAt = DateTime.utc(2026, 7, 1, 9, 0);
      final original = AppSettings(
        businessStartHour: 7,
        businessEndHour: 21,
        maxBookingMinutes: 180,
        bookingHorizonDays: 14,
        confirmationMode: ConfirmationMode.approval,
        checkInWindowMinutes: 10,
        reminderMinutesBefore: 30,
        updatedAt: updatedAt,
      );

      final cloud = original.toCloudMap()
        ..['updatedAt'] = Timestamp.fromDate(updatedAt);
      final restored = AppSettings.fromCloudMap(cloud);

      expect(restored.businessStartHour, 7);
      expect(restored.businessEndHour, 21);
      expect(restored.maxBookingMinutes, 180);
      expect(restored.bookingHorizonDays, 14);
      expect(restored.confirmationMode, ConfirmationMode.approval);
      expect(restored.checkInWindowMinutes, 10);
      expect(restored.reminderMinutesBefore, 30);
      expect(restored.updatedAt?.toUtc(), updatedAt);
    });

    test('fromCloudMap ignores legacy slotSizeMinutes', () {
      final restored = AppSettings.fromCloudMap({
        'slotSizeMinutes': 30,
        'maxBookingMinutes': 120,
      });

      expect(restored.maxBookingMinutes, 120);
      expect(restored.toCloudMap().containsKey('slotSizeMinutes'), isFalse);
    });
  });
}
