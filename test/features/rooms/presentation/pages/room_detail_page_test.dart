import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/amenity.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/features/rooms/presentation/pages/room_detail_page.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _MockLocalDatabase extends Mock implements LocalDatabase {}

class _MockSyncManager extends Mock implements DatabaseSyncManager {
  _MockSyncManager() {
    when(() => appSettings).thenReturn(AppSettings.defaults());
    when(() => appSettingsListenable)
        .thenReturn(ValueNotifier(AppSettings.defaults()));
    when(() => lastSuccessfulPullAt).thenReturn(DateTime.utc(2026, 6, 18));
  }
}

class _MockAuthViewModel extends Mock implements AuthViewModel {}

void main() {
  late _MockLocalDatabase db;
  late _MockSyncManager syncManager;
  late _MockAuthViewModel auth;

  setUp(() {
    db = _MockLocalDatabase();
    when(() => db.getAmenities()).thenAnswer(
      (_) async => [
        Amenity(id: 'Projector', name: 'Projector'),
        Amenity(id: 'Whiteboard', name: 'Whiteboard'),
      ],
    );
    syncManager = _MockSyncManager();
    auth = _MockAuthViewModel();
    when(() => auth.isAdmin).thenReturn(false);
    when(() => auth.user).thenReturn(null);
  });

  Widget wrap(Widget child) {
    return MultiProvider(
      providers: [
        Provider<LocalDatabase>.value(value: db),
        Provider<DatabaseSyncManager>.value(value: syncManager),
        ChangeNotifierProvider<AuthViewModel>.value(value: auth),
      ],
      child: MaterialApp(home: child),
    );
  }

  testWidgets('unknown room shows calm message with Back to rooms',
      (tester) async {
    when(() => db.getRoomById('missing')).thenAnswer((_) async => null);

    await tester.pumpWidget(wrap(const RoomDetailPage(roomId: 'missing')));
    await tester.pumpAndSettle();

    expect(find.text('This room is no longer available.'), findsOneWidget);
    expect(find.text('Back to rooms'), findsOneWidget);
  });

  testWidgets('known room shows facts, amenities, Directions, and schedule',
      (tester) async {
    final room = Room(
      id: 'r1',
      name: 'Boardroom Alpha',
      capacity: 12,
      location: 'Floor 2, Wing A',
      amenityIds: const ['Projector', 'Whiteboard'],
      latitude: 37.42,
      longitude: -122.08,
    );
    when(() => db.getRoomById('r1')).thenAnswer((_) async => room);
    when(() => db.getBookings(roomId: 'r1'))
        .thenAnswer((_) async => const <Booking>[]);

    await tester.pumpWidget(wrap(RoomDetailPage(
      roomId: 'r1',
      clock: () => DateTime(2026, 12, 27, 10, 0),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Boardroom Alpha'), findsWidgets);
    expect(find.text('12 people · Floor 2, Wing A'), findsOneWidget);
    expect(find.text('Projector'), findsOneWidget);
    expect(find.text('Whiteboard'), findsOneWidget);
    expect(find.text('Directions'), findsOneWidget);
    expect(find.text('Schedule'), findsOneWidget);
  });
}
