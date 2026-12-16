import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';

import '../../../helpers/test_helpers.dart';

void main() {
  group('Room', () {
    test('toLocalMap and fromLocalMap round-trip', () {
      final original = aRoom(
        imageUrl: 'https://example.com/room.png',
        amenityIds: const ['am-1', 'am-2'],
        isActive: false,
      );

      final roundTripped = Room.fromLocalMap(original.toLocalMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.name, original.name);
      expect(roundTripped.capacity, original.capacity);
      expect(roundTripped.location, original.location);
      expect(roundTripped.description, original.description);
      expect(roundTripped.imageUrl, original.imageUrl);
      expect(roundTripped.amenityIds, original.amenityIds);
      expect(roundTripped.latitude, original.latitude);
      expect(roundTripped.longitude, original.longitude);
      expect(roundTripped.isActive, original.isActive);
      expect(
        roundTripped.updatedAt.millisecondsSinceEpoch,
        original.updatedAt.millisecondsSinceEpoch,
      );
    });

    test('toCloudMap and fromCloudMap round-trip', () {
      final original = aRoom(
        updatedAt: DateTime.utc(2026, 6, 15, 10, 30),
      );

      final roundTripped =
          Room.fromCloudMap(original.id, original.toCloudMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.name, original.name);
      expect(roundTripped.capacity, original.capacity);
      expect(roundTripped.location, original.location);
      expect(roundTripped.amenityIds, original.amenityIds);
      expect(roundTripped.isActive, original.isActive);
      expect(
        roundTripped.updatedAt.millisecondsSinceEpoch,
        original.updatedAt.millisecondsSinceEpoch,
      );
    });

    test(
        'fromCloudMap parses Firestore Timestamp and missing optional fields default',
        () {
      final ts = Timestamp.fromDate(DateTime.utc(2026, 1, 2, 8, 0));
      final room = Room.fromCloudMap('room-2', {
        'name': 'Focus Pod',
        'capacity': 4,
        'location': 'Floor 1',
        'updatedAt': ts,
      });

      expect(room.id, 'room-2');
      expect(room.description, isNull);
      expect(room.imageUrl, isNull);
      expect(room.amenityIds, isEmpty);
      expect(room.latitude, isNull);
      expect(room.longitude, isNull);
      expect(room.isActive, isTrue);
      expect(room.updatedAt.toUtc(), DateTime.utc(2026, 1, 2, 8, 0));
    });

    test('fromLocalMap handles null or empty amenity_ids', () {
      final room = Room.fromLocalMap({
        'id': 'room-3',
        'name': 'Quiet Booth',
        'capacity': 2,
        'location': 'Floor 3',
        'amenity_ids': '',
        'updated_at': 1700000000000,
      });

      expect(room.amenityIds, isEmpty);
      expect(room.isActive, isFalse);
      expect(room.description, isNull);
    });
  });
}
