import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/features/auth/presentation/pages/profile_page.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/test_helpers.dart';

void main() {
  group('ProfilePage', () {
    testWidgets('shows Member badge for member user', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo = FakeAuthRepository(initialUser: aUser(role: 'member'));
      final authVm = AuthViewModel(repo, prefs)..init();
      addTearDown(() {
        authVm.dispose();
        repo.dispose();
      });

      await pumpWithProviders(
        tester,
        const ProfilePage(),
        authViewModel: authVm,
      );
      await tester.pumpAndSettle();

      expect(find.text('Member'), findsOneWidget);
      expect(find.text('Admin'), findsNothing);
    });

    testWidgets('shows Admin badge for admin user', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final repo = FakeAuthRepository(initialUser: aUser(role: 'admin'));
      final authVm = AuthViewModel(repo, prefs)..init();
      addTearDown(() {
        authVm.dispose();
        repo.dispose();
      });

      await pumpWithProviders(
        tester,
        const ProfilePage(),
        authViewModel: authVm,
      );
      await tester.pumpAndSettle();

      expect(find.text('Admin'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Text && w.data == 'Member'),
          findsNothing);
    });
  });
}
