import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/models/amenity.dart';

import '../../../helpers/test_helpers.dart';

void main() {
  group('Amenity', () {
    test('toLocalMap and fromLocalMap round-trip', () {
      final original = anAmenity();

      final roundTripped = Amenity.fromLocalMap(original.toLocalMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.name, original.name);
      expect(roundTripped.description, original.description);
      expect(roundTripped.icon, original.icon);
      expect(roundTripped.metadata, original.metadata);
      expect(
        roundTripped.updatedAt.millisecondsSinceEpoch,
        original.updatedAt.millisecondsSinceEpoch,
      );
    });

    test('toCloudMap and fromCloudMap round-trip', () {
      final original = anAmenity();

      final roundTripped =
          Amenity.fromCloudMap(original.id, original.toCloudMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.name, original.name);
      expect(roundTripped.description, original.description);
      expect(roundTripped.icon, original.icon);
      expect(roundTripped.metadata, original.metadata);
      expect(
        roundTripped.updatedAt.millisecondsSinceEpoch,
        original.updatedAt.millisecondsSinceEpoch,
      );
    });

    test('missing optional fields default', () {
      final local = Amenity.fromLocalMap({
        'id': 'am-2',
        'name': 'Whiteboard',
        'metadata': 'invalid-json',
        'updated_at': 1700000000000,
      });

      expect(local.description, isNull);
      expect(local.icon, isNull);
      expect(local.metadata, isEmpty);

      final cloud = Amenity.fromCloudMap('am-3', {
        'name': 'Speakerphone',
      });

      expect(cloud.description, isNull);
      expect(cloud.icon, isNull);
      expect(cloud.metadata, isEmpty);
    });
  });
}
