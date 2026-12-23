import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  test('in-memory db opens at schema v6', () async {
    final dbWrapper = testLocalDatabase();
    addTearDown(dbWrapper.close);

    final db = await dbWrapper.database;
    final versionResult = await db.rawQuery('PRAGMA user_version');
    final version = versionResult.first.values.first as int;

    expect(version, 6);

    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final tableNames = tables.map((row) => row['name'] as String).toSet();
    expect(
      tableNames,
      containsAll(<String>{'rooms', 'bookings', 'users', 'amenities'}),
    );
  });

  test('fake firestore round-trips a doc', () async {
    final firestore = fakeFirestore();
    await firestore.collection('rooms').doc('room-1').set({
      'name': 'Boardroom Alpha',
      'capacity': 10,
    });

    final snap = await firestore.collection('rooms').doc('room-1').get();
    expect(snap.exists, isTrue);
    expect(snap.data(), <String, dynamic>{
      'name': 'Boardroom Alpha',
      'capacity': 10,
    });
  });
}
