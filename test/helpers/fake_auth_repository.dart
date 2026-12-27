import 'dart:async';

import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';
import 'package:meeting_room_booking/features/auth/domain/repositories/auth_repository.dart';

/// Controllable in-memory [AuthRepository] fake for unit and widget tests.
class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({
    UserProfile? initialUser,
    bool emitInitial = true,
  }) : _currentUser = initialUser {
    if (emitInitial) {
      Future<void>.microtask(() {
        if (!_controller.isClosed) {
          _controller.add(_currentUser);
        }
      });
    }
  }

  final StreamController<UserProfile?> _controller =
      StreamController<UserProfile?>.broadcast();

  UserProfile? _currentUser;

  Object? loginError;
  Object? registerError;
  Object? updateProfileError;
  Object? resetPasswordError;
  Object? changePasswordError;
  Object? logoutError;

  String? lastLoginEmail;
  String? lastLoginPassword;
  String? lastResetEmail;
  String? lastChangedCurrentPassword;
  String? lastChangedNewPassword;
  Map<String, dynamic>? lastRegisteredArgs;
  UserProfile? lastUpdatedProfile;
  int logoutCalls = 0;

  void emitUser(UserProfile? user) {
    _currentUser = user;
    if (!_controller.isClosed) {
      _controller.add(user);
    }
  }

  void emitStreamError(Object error) {
    if (!_controller.isClosed) {
      _controller.addError(error);
    }
  }

  @override
  Stream<UserProfile?> userStream() => _controller.stream;

  @override
  Future<void> refreshUser() async {}

  @override
  Future<void> login(String email, String password) async {
    lastLoginEmail = email;
    lastLoginPassword = password;
    if (loginError != null) {
      throw loginError!;
    }
    final user = _currentUser ??
        UserProfile(
          uid: 'user-1',
          fullName: 'Asha Example',
          email: email,
          employeeId: 'EMP-1001',
          department: 'Engineering',
        );
    emitUser(user);
  }

  @override
  Future<UserProfile> register({
    required String fullName,
    required String email,
    required String employeeId,
    required String department,
    required String password,
  }) async {
    lastRegisteredArgs = {
      'fullName': fullName,
      'email': email,
      'employeeId': employeeId,
      'department': department,
      'password': password,
    };
    if (registerError != null) {
      throw registerError!;
    }
    final profile = UserProfile(
      uid: 'user-new',
      fullName: fullName,
      email: email,
      employeeId: employeeId,
      department: department,
    );
    emitUser(profile);
    return profile;
  }

  @override
  Future<UserProfile> updateProfile(UserProfile profile) async {
    lastUpdatedProfile = profile;
    if (updateProfileError != null) {
      throw updateProfileError!;
    }
    emitUser(profile);
    return profile;
  }

  @override
  Future<void> resetPassword(
      String email, String code, String newPassword) async {
    lastResetEmail = email;
    if (resetPasswordError != null) {
      throw resetPasswordError!;
    }
  }

  @override
  Future<void> changePassword(
      String currentPassword, String newPassword) async {
    lastChangedCurrentPassword = currentPassword;
    lastChangedNewPassword = newPassword;
    if (changePasswordError != null) {
      throw changePasswordError!;
    }
  }

  @override
  Future<void> logout() async {
    logoutCalls += 1;
    if (logoutError != null) {
      throw logoutError!;
    }
    emitUser(null);
  }

  void dispose() {
    _controller.close();
  }
}
