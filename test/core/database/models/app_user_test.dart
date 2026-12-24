import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/models/app_user.dart';

import '../../../helpers/test_helpers.dart';

void main() {
  group('AppUser', () {
    test('toLocalMap and fromLocalMap round-trip', () {
      final original = anAppUser(
        photoUrl: 'https://example.com/avatar.png',
        role: 'admin',
        isActive: false,
        isAdmin: true,
      );

      final roundTripped = AppUser.fromLocalMap(original.toLocalMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.email, original.email);
      expect(roundTripped.displayName, original.displayName);
      expect(roundTripped.department, original.department);
      expect(roundTripped.photoUrl, original.photoUrl);
      expect(roundTripped.role, 'admin');
      expect(roundTripped.isActive, isFalse);
      expect(roundTripped.isAdmin, isTrue);
      expect(
        roundTripped.createdAt.millisecondsSinceEpoch,
        original.createdAt.millisecondsSinceEpoch,
      );
      expect(
        roundTripped.updatedAt.millisecondsSinceEpoch,
        original.updatedAt.millisecondsSinceEpoch,
      );
    });

    test('toCloudMap and fromCloudMap round-trip', () {
      final original = anAppUser(
        role: 'admin',
        isAdmin: true,
      );

      final roundTripped =
          AppUser.fromCloudMap(original.id, original.toCloudMap());

      expect(roundTripped.id, original.id);
      expect(roundTripped.email, original.email);
      expect(roundTripped.displayName, original.displayName);
      expect(roundTripped.department, original.department);
      expect(roundTripped.role, 'admin');
      expect(roundTripped.isActive, isTrue);
      expect(roundTripped.isAdmin, isTrue);
      expect(
        roundTripped.updatedAt.millisecondsSinceEpoch,
        original.updatedAt.millisecondsSinceEpoch,
      );
    });

    test('missing optional fields default', () {
      final local = AppUser.fromLocalMap({
        'id': 'u-2',
        'email': 'bharat@example.com',
        'created_at': 1700000000000,
        'updated_at': 1700000000000,
      });

      expect(local.displayName, isNull);
      expect(local.department, isNull);
      expect(local.photoUrl, isNull);
      expect(local.role, 'member');
      expect(local.isActive, isFalse);
      expect(local.isAdmin, isFalse);

      final cloud = AppUser.fromCloudMap('u-3', {
        'email': 'carmen@example.com',
      });

      expect(cloud.displayName, isNull);
      expect(cloud.role, 'member');
      expect(cloud.isActive, isTrue);
      expect(cloud.isAdmin, isFalse);
    });
  });

  test('fromCloudMap keeps dates stored as Firestore Timestamps', () {
    final created = DateTime.utc(2030, 1, 2, 3, 4);
    final cloud = anAppUser().toCloudMap()
      ..['createdAt'] = Timestamp.fromDate(created)
      ..['updatedAt'] = Timestamp.fromDate(created);
    final user = AppUser.fromCloudMap('u-ts', cloud);
    expect(user.createdAt.toUtc(), created);
    expect(user.updatedAt.toUtc(), created);
  });

  test('fromCloudMap reads fullName and active fallback fields', () {
    final user = AppUser.fromCloudMap('u-full', {
      'email': 'asha@example.com',
      'fullName': 'Asha Fullname',
      'role': 'admin',
      'active': false,
    });
    expect(user.displayName, 'Asha Fullname');
    expect(user.isActive, isFalse);
    expect(user.role, 'admin');
  });

  test('toCloudMap writes the role and no isAdmin flag', () {
    final map = AppUser.fromCloudMap('u-a', {'role': 'admin'}).toCloudMap();
    expect(map['role'], 'admin');
    expect(map.containsKey('isAdmin'), isFalse);
  });

  test('fromCloudMap ignores a legacy isAdmin flag', () {
    final member = AppUser.fromCloudMap(
      'u-legacy',
      {'role': 'member', 'isAdmin': true},
    );
    expect(member.isAdmin, isFalse);
    final admin = AppUser.fromCloudMap(
      'u-admin',
      {'role': 'admin', 'isAdmin': false},
    );
    expect(admin.isAdmin, isTrue);
  });
}
