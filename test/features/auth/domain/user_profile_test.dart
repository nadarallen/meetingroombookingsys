import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';

import '../../../helpers/test_helpers.dart';

void main() {
  group('UserProfile', () {
    test('role defaults to member when missing or blank', () {
      final fromDefault = aUser();
      expect(fromDefault.role, 'member');

      final fromMissing = UserProfile.fromMap('u-1', {
        'fullName': 'Asha Example',
        'email': 'asha@example.com',
      });
      expect(fromMissing.role, 'member');

      final fromBlank = UserProfile.fromMap('u-2', {
        'fullName': 'Asha Example',
        'role': '   ',
      });
      expect(fromBlank.role, 'member');
    });

    test('role parsing is case-insensitive and trimmed', () {
      final profile = UserProfile.fromMap('u-3', {
        'fullName': 'Asha Example',
        'role': '  AdMiN ',
      });

      expect(profile.role, 'admin');
      expect(profile.isAdmin, isTrue);
    });

    test('isAdmin only for admin', () {
      expect(aUser(role: 'member').isAdmin, isFalse);
      expect(aUser(role: 'guest').isAdmin, isFalse);
      expect(aUser(role: 'admin').isAdmin, isTrue);
      expect(aUser(role: 'ADMIN').isAdmin, isTrue);
    });

    test('copyWith keeps role when role is omitted', () {
      final admin = aUser(role: 'admin');
      final updated = admin.copyWith(fullName: 'Asha Updated');

      expect(updated.fullName, 'Asha Updated');
      expect(updated.role, 'admin');
      expect(updated.isAdmin, isTrue);
    });
  });
}
