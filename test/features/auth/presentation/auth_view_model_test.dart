import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/features/auth/domain/errors/auth_failure.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/test_helpers.dart';

void main() {
  late FakeAuthRepository repo;
  late SharedPreferences prefs;
  late AuthViewModel viewModel;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    repo = FakeAuthRepository(emitInitial: false);
    viewModel = AuthViewModel(repo, prefs);
  });

  tearDown(() {
    viewModel.dispose();
    repo.dispose();
  });

  group('AuthViewModel', () {
    test('init listens to user stream', () async {
      expect(viewModel.isInitialized, isFalse);

      await viewModel.init();
      repo.emitUser(aUser());
      await Future<void>.delayed(Duration.zero);

      expect(viewModel.isInitialized, isTrue);
      expect(viewModel.isAuthenticated, isTrue);
      expect(viewModel.user?.email, 'asha@example.com');
    });

    test('login success sets user and clears error', () async {
      await viewModel.init();
      repo.loginError = const AuthFailure('Bad credentials');
      expect(
          await viewModel.login('asha@example.com', 'wrong', remember: false),
          isFalse);
      expect(viewModel.errorMessage, 'Bad credentials');

      repo.loginError = null;
      final ok = await viewModel.login('asha@example.com', 'secret123',
          remember: true);
      await Future<void>.delayed(Duration.zero);

      expect(ok, isTrue);
      expect(viewModel.errorMessage, isNull);
      expect(viewModel.isAuthenticated, isTrue);
      expect(viewModel.user?.email, 'asha@example.com');
    });

    test('login failure maps AuthFailure to message', () async {
      await viewModel.init();
      repo.loginError = const AuthFailure('Invalid email or password.');

      final ok = await viewModel.login(
        'asha@example.com',
        'wrongpass',
        remember: false,
      );

      expect(ok, isFalse);
      expect(viewModel.errorMessage, 'Invalid email or password.');
      expect(viewModel.isBusy(AuthOperation.login), isFalse);
    });

    test('remember me persists email and clears when disabled', () async {
      await viewModel.init();

      await viewModel.login(
        '  asha@example.com  ',
        'secret123',
        remember: true,
      );
      expect(viewModel.rememberMe, isTrue);
      expect(viewModel.rememberedEmail, 'asha@example.com');
      expect(prefs.getBool('remember_me'), isTrue);
      expect(prefs.getString('remember_me_email'), 'asha@example.com');

      await viewModel.setRememberMe(false);
      expect(viewModel.rememberMe, isFalse);
      expect(viewModel.rememberedEmail, isNull);
      expect(prefs.getString('remember_me_email'), isNull);
    });

    test('logout clears user', () async {
      await viewModel.init();
      repo.emitUser(aUser());
      await Future<void>.delayed(Duration.zero);
      expect(viewModel.isAuthenticated, isTrue);

      final ok = await viewModel.logout();
      await Future<void>.delayed(Duration.zero);

      expect(ok, isTrue);
      expect(repo.logoutCalls, 1);
      expect(viewModel.isAuthenticated, isFalse);
      expect(viewModel.user, isNull);
    });

    test('resetPassword error path surfaces AuthFailure message', () async {
      await viewModel.init();
      repo.resetPasswordError = const AuthFailure('Invalid reset code.');

      final ok = await viewModel.resetPassword(
        'missing@example.com',
        '123456',
        'correct horse battery',
      );

      expect(ok, isFalse);
      expect(viewModel.errorMessage, 'Invalid reset code.');
      expect(viewModel.isBusy(AuthOperation.resetPassword), isFalse);
    });
  });
}
