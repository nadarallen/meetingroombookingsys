import '../entities/user_profile.dart';

abstract class AuthRepository {
  Stream<UserProfile?> userStream();

  Future<void> refreshUser();

  Future<void> login(String email, String password);

  Future<UserProfile> register({
    required String fullName,
    required String email,
    required String employeeId,
    required String department,
    required String password,
  });

  Future<UserProfile> updateProfile(UserProfile profile);

  Future<void> resetPassword(String email, String code, String newPassword);

  Future<void> changePassword(String currentPassword, String newPassword);

  Future<void> logout();
}
