import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  test('in-memory db opens at schema v6', () async {
    final dbWrapper = testLocalDatabase();
    addTearDown(dbWrapper.close);

    final db = await dbWrapper.database;
    final versionResult = await db.rawQuery('PRAGMA user_version');
    final version = versionResult.first.values.first as int;

    expect(version, 7);

    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final tableNames = tables.map((row) => row['name'] as String).toSet();
    expect(
      tableNames,
      containsAll(<String>{'rooms', 'bookings', 'users', 'amenities'}),
    );
  });

  test('fake api stores rooms', () async {
    final api = FakeApi();
    api.rooms['room-1'] = {
      'id': 'room-1',
      'name': 'Boardroom Alpha',
      'capacity': 10,
    };

    expect(api.rooms['room-1']?['name'], 'Boardroom Alpha');
  });
}
