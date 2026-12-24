import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/features/auth/data/datasources/auth_remote_datasource.dart';
import 'package:meeting_room_booking/features/auth/data/repositories/auth_repository_impl.dart';

void main() {
  test('userStream emits live role updates when user document changes',
      () async {
    final firestore = FakeFirebaseFirestore();
    final mockUser = MockUser(
      uid: 'u-live',
      email: 'asha@example.com',
      displayName: 'Asha Example',
    );
    final auth = MockFirebaseAuth(mockUser: mockUser, signedIn: true);

    await firestore.collection('users').doc('u-live').set({
      'fullName': 'Asha Example',
      'email': 'asha@example.com',
      'employeeId': 'EMP-1',
      'department': 'Engineering',
      'role': 'member',
    });

    final repo = AuthRepositoryImpl(
      AuthRemoteDataSource(auth: auth, firestore: firestore),
    );

    final roles = <String>[];
    final sub = repo.userStream().listen((profile) {
      if (profile != null) {
        roles.add(profile.role);
      }
    });
    addTearDown(sub.cancel);

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(roles, ['member']);

    await firestore.collection('users').doc('u-live').update({'role': 'admin'});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(roles, ['member', 'admin']);

    await firestore
        .collection('users')
        .doc('u-live')
        .update({'role': 'member'});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(roles, ['member', 'admin', 'member']);
  });
}
