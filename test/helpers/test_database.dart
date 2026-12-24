import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Opens an isolated in-memory [LocalDatabase] backed by `sqflite_common_ffi`.
LocalDatabase testLocalDatabase() {
  sqfliteFfiInit();
  return LocalDatabase.forTesting(factory: databaseFactoryFfi);
}

/// Same, for `testWidgets`: the default factory answers from another isolate,
/// which never completes under the fake clock and hangs the test.
LocalDatabase testWidgetLocalDatabase() {
  sqfliteFfiInit();
  return LocalDatabase.forTesting(factory: databaseFactoryFfiNoIsolate);
}

/// Returns a fresh [FakeFirebaseFirestore] instance for offline tests.
FakeFirebaseFirestore fakeFirestore() => FakeFirebaseFirestore();
