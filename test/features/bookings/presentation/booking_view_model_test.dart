import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/slot_day.dart';
import 'package:meeting_room_booking/features/bookings/presentation/viewmodels/booking_view_model.dart';
import 'package:meeting_room_booking/features/ml/services/analytics_service.dart';
import 'package:meeting_room_booking/features/ml/services/noshow_predictor.dart';
import 'package:meeting_room_booking/features/ml/services/recommendation_service.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/test_helpers.dart';

class _MockFirestoreService extends Mock implements FirestoreService {}

void main() {
  setUpAll(() {
    registerFallbackValue(aBooking());
    registerFallbackValue(BookingStatus.pending);
  });

  late LocalDatabase localDb;
  late FakeFirebaseFirestore firestore;
  late DatabaseSyncManager syncManager;
  late String? currentUserId;
  late BookingViewModel viewModel;

  setUp(() async {
    localDb = testLocalDatabase();
    firestore = fakeFirestore();
    syncManager = DatabaseSyncManager(
      localDatabase: localDb,
      remoteService: FirestoreService(firestore: firestore),
      clock: () => DateTime(2026, 6, 15, 8, 0),
    );
    currentUserId = 'user-1';
    viewModel = BookingViewModel(
      syncManager: syncManager,
      localDatabase: localDb,
      currentUserId: () => currentUserId,
    );

    await localDb.upsertRoom(aRoom(id: 'room-1'));
    await localDb.upsertRoom(aRoom(id: 'room-2', name: 'Room Beta'));
    await localDb.upsertUser(anAppUser(id: 'user-1'));
  });

  tearDown(() async {
    viewModel.dispose();
    await syncManager.dispose();
    await localDb.close();
  });

  group('BookingViewModel', () {
    test('load sorts by startTime and filters by room', () async {
      final t0 = DateTime.utc(2026, 6, 15, 9, 0);
      await localDb.upsertBookings([
        aBooking(
          id: 'b-late',
          roomId: 'room-1',
          startTime: t0.add(const Duration(hours: 3)),
          endTime: t0.add(const Duration(hours: 4)),
        ),
        aBooking(
          id: 'b-other',
          roomId: 'room-2',
          startTime: t0.add(const Duration(hours: 1)),
          endTime: t0.add(const Duration(hours: 2)),
        ),
        aBooking(
          id: 'b-early',
          roomId: 'room-1',
          startTime: t0,
          endTime: t0.add(const Duration(hours: 1)),
        ),
      ]);

      await viewModel.load(roomId: 'room-1');

      expect(viewModel.bookings.map((b) => b.id), ['b-early', 'b-late']);
      expect(viewModel.loading, isFalse);
      expect(viewModel.error, isNull);
    });

    test('createBooking success returns true and refreshes', () async {
      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final end = start.add(const Duration(hours: 1));

      final ok = await viewModel.createBooking(
        roomId: 'room-1',
        start: start,
        end: end,
        title: 'Design Review',
      );

      expect(ok, isTrue);
      expect(viewModel.error, isNull);
      expect(viewModel.bookings, hasLength(1));
      expect(viewModel.bookings.first.title, 'Design Review');
    });

    test('createBooking conflict returns false with error', () async {
      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final end = start.add(const Duration(hours: 1));
      await localDb.upsertBooking(
        aBooking(
          id: 'existing',
          roomId: 'room-1',
          startTime: start,
          endTime: end,
        ),
      );

      final ok = await viewModel.createBooking(
        roomId: 'room-1',
        start: start.add(const Duration(minutes: 15)),
        end: end.add(const Duration(minutes: 15)),
        title: 'Conflicting Meeting',
      );

      expect(ok, isFalse);
      expect(viewModel.error, roomAlreadyBookedMessage);
    });

    test('createBooking without user returns false', () async {
      currentUserId = null;
      final start = DateTime.utc(2026, 6, 15, 10, 0);

      final ok = await viewModel.createBooking(
        roomId: 'room-1',
        start: start,
        end: start.add(const Duration(hours: 1)),
      );

      expect(ok, isFalse);
      expect(viewModel.error, 'You must be signed in to create a booking.');
    });

    test('cancelBooking updates status', () async {
      final booking = aBooking(
        id: 'b-cancel',
        roomId: 'room-1',
        status: BookingStatus.confirmed,
      );
      await localDb.upsertBooking(booking);
      await firestore
          .collection('bookings')
          .doc('b-cancel')
          .set(booking.toCloudMap());
      await viewModel.load(roomId: 'room-1');

      final ok = await viewModel.cancelBooking('b-cancel');

      expect(ok, isTrue);
      expect(viewModel.bookings.single.status, BookingStatus.cancelled);
    });

    test('refresh reloads active room filter', () async {
      await localDb.upsertBooking(aBooking(id: 'b-1', roomId: 'room-1'));
      await viewModel.load(roomId: 'room-1');
      expect(viewModel.bookings, hasLength(1));

      await localDb.upsertBooking(
        aBooking(
          id: 'b-2',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 13, 0),
          endTime: DateTime.utc(2026, 6, 15, 14, 0),
        ),
      );
      await viewModel.refresh();
      expect(viewModel.bookings, hasLength(2));
    });

    test(
        'updateBooking handles unauthenticated, conflict, success, and clearError',
        () async {
      final t0 = DateTime.utc(2026, 6, 15, 9, 0);
      final b1 = aBooking(
        id: 'b-1',
        roomId: 'room-1',
        startTime: t0,
        endTime: t0.add(const Duration(hours: 1)),
        title: 'Original',
      );
      final b2 = aBooking(
        id: 'b-2',
        roomId: 'room-1',
        startTime: t0.add(const Duration(hours: 2)),
        endTime: t0.add(const Duration(hours: 3)),
        title: 'Slot Two',
      );
      await syncManager.createBooking(b1);
      await syncManager.createBooking(b2);
      await viewModel.load(roomId: 'room-1');

      // Unauthenticated guard.
      currentUserId = null;
      expect(
        await viewModel.updateBooking(
          bookingId: 'b-1',
          roomId: 'room-1',
          start: t0,
          end: t0.add(const Duration(hours: 1)),
          title: 'Nope',
        ),
        isFalse,
      );
      expect(viewModel.error, 'You must be signed in to update a booking.');
      viewModel.clearError();
      expect(viewModel.error, isNull);

      currentUserId = 'user-1';
      // Conflict with b2 returns false with conflict message.
      expect(
        await viewModel.updateBooking(
          bookingId: 'b-1',
          roomId: 'room-1',
          start: t0.add(const Duration(hours: 2)),
          end: t0.add(const Duration(hours: 3)),
          title: 'Conflict',
        ),
        isFalse,
      );
      expect(viewModel.error, roomAlreadyBookedMessage);

      // Valid update succeeds and refreshes.
      expect(
        await viewModel.updateBooking(
          bookingId: 'b-1',
          roomId: 'room-1',
          start: t0,
          end: t0.add(const Duration(minutes: 45)),
          title: 'Updated Title',
        ),
        isTrue,
      );
      expect(viewModel.bookings.first.title, 'Updated Title');
    });

    test('createBooking generates UUID v4 id', () async {
      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final ok = await viewModel.createBooking(
        roomId: 'room-1',
        start: start,
        end: start.add(const Duration(hours: 1)),
        title: 'UUID Check',
      );

      expect(ok, isTrue);
      final id = viewModel.bookings.single.id;
      final uuidV4 = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      expect(uuidV4.hasMatch(id), isTrue);
    });

    test(
        'offline save says it was saved on this device for create, update and cancel',
        () async {
      final mockRemote = _MockFirestoreService();
      final offline =
          FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
      when(() => mockRemote.createBookingWithConflictCheck(any()))
          .thenThrow(offline);
      when(() => mockRemote.updateBookingWithConflictCheck(any()))
          .thenThrow(offline);
      when(() => mockRemote.updateBookingStatus(any(), any()))
          .thenThrow(offline);

      var offlineCallbackCount = 0;
      final offlineSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => DateTime(2026, 6, 15, 8, 0),
      );
      final offlineVm = BookingViewModel(
        syncManager: offlineSync,
        localDatabase: localDb,
        currentUserId: () => 'user-1',
        onOfflineSave: () => offlineCallbackCount += 1,
      );
      addTearDown(() async {
        offlineVm.dispose();
        await offlineSync.dispose();
      });

      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final created = await offlineVm.createBooking(
        roomId: 'room-1',
        start: start,
        end: start.add(const Duration(hours: 1)),
        title: 'Offline Meeting',
      );
      expect(created, isTrue);
      expect(offlineVm.error, isNull);
      expect(offlineVm.infoMessage,
          "Saved on this device. It will sync when you're back online.");
      expect(offlineCallbackCount, 1);

      final id = offlineVm.bookings.single.id;
      final updated = await offlineVm.updateBooking(
        bookingId: id,
        roomId: 'room-1',
        start: start,
        end: start.add(const Duration(minutes: 90)),
        title: 'Offline Updated',
      );
      expect(updated, isTrue);
      expect(offlineVm.infoMessage,
          "Saved on this device. It will sync when you're back online.");
      expect(offlineCallbackCount, 2);

      final cancelled = await offlineVm.cancelBooking(id);
      expect(cancelled, isTrue);
      expect(offlineVm.infoMessage,
          "Saved on this device. It will sync when you're back online.");
      expect(offlineCallbackCount, 3);
    });

    test('permission-denied on createBooking returns false with error',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.createBookingWithConflictCheck(any())).thenThrow(
        FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
        ),
      );
      final deniedSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => DateTime(2026, 6, 15, 8, 0),
      );
      final deniedVm = BookingViewModel(
        syncManager: deniedSync,
        localDatabase: localDb,
        currentUserId: () => 'user-1',
      );
      addTearDown(() async {
        deniedVm.dispose();
        await deniedSync.dispose();
      });

      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final ok = await deniedVm.createBooking(
        roomId: 'room-1',
        start: start,
        end: start.add(const Duration(hours: 1)),
        title: 'Denied Meeting',
      );

      expect(ok, isFalse);
      expect(deniedVm.infoMessage, isNull);
      expect(deniedVm.error, contains('permission'));
      expect(await localDb.getBookings(), isEmpty);
    });

    test(
        'checkIn inside window succeeds; before window fails; after window marks noShow',
        () async {
      final start = DateTime.utc(2026, 7, 1, 9, 0);
      final end = DateTime.utc(2026, 7, 1, 10, 0);
      await viewModel.createBooking(
        roomId: 'room-1',
        start: start,
        end: end,
        title: 'Standup',
      );
      final id = viewModel.bookings.single.id;

      // Before window (08:30 < 08:45): fails
      expect(
        await viewModel.checkIn(id, now: DateTime.utc(2026, 7, 1, 8, 30)),
        isFalse,
      );
      expect(viewModel.error, contains('opens 15 minutes before'));

      // Inside window (09:05): marks checkedIn
      expect(
        await viewModel.checkIn(id, now: DateTime.utc(2026, 7, 1, 9, 5)),
        isTrue,
      );
      expect(viewModel.bookings.single.checkedIn, isTrue);

      // Second booking missed check-in (09:20 > 09:15): becomes noShow
      await viewModel.createBooking(
        roomId: 'room-2',
        start: start,
        end: end,
        title: 'Missed',
      );
      await viewModel.load();
      final missedId =
          viewModel.bookings.firstWhere((b) => b.roomId == 'room-2').id;
      expect(
        await viewModel.checkIn(missedId, now: DateTime.utc(2026, 7, 1, 9, 20)),
        isFalse,
      );
      expect(
        (await localDb.getBookingById(missedId))?.status,
        BookingStatus.noShow,
      );
    });

    test(
        'approveBooking and rejectBooking transition pending bookings in approval mode',
        () async {
      await firestore.collection('settings').doc('app').set(
            const AppSettings(confirmationMode: ConfirmationMode.approval)
                .toCloudMap(),
          );
      final start = DateTime.utc(2026, 7, 1, 11, 0);
      await viewModel.createBooking(
        roomId: 'room-1',
        start: start,
        end: start.add(const Duration(minutes: 30)),
        title: 'Needs Approval',
      );
      final id = viewModel.bookings.single.id;
      expect(viewModel.bookings.single.status, BookingStatus.pending);

      expect(await viewModel.approveBooking(id), isTrue);
      expect(
          (await localDb.getBookingById(id))?.status, BookingStatus.confirmed);

      await viewModel.createBooking(
        roomId: 'room-2',
        start: start,
        end: start.add(const Duration(minutes: 30)),
        title: 'Will Reject',
      );
      await viewModel.load();
      final rejectId =
          viewModel.bookings.firstWhere((b) => b.roomId == 'room-2').id;
      expect(await viewModel.rejectBooking(rejectId), isTrue);
      expect(
        (await localDb.getBookingById(rejectId))?.status,
        BookingStatus.rejected,
      );
      expect(
        (await firestore
                .doc('rooms/room-2/days/${SlotDay.of(start, start).day}')
                .get())
            .data()?['taken'],
        isEmpty,
      );
    });

    test(
        'recommendations appear after a confirmed past booking and completed/noShow feed analytics and predictor',
        () async {
      final pastStart = DateTime(2026, 6, 15, 10, 0);
      final pastEnd = pastStart.add(const Duration(hours: 1));
      await viewModel.createBooking(
        roomId: 'room-1',
        start: pastStart,
        end: pastEnd,
        title: 'Past Confirmed Meeting',
      );

      final recsConfirmed = await RecommendationService(localDatabase: localDb)
          .getRecommendedRooms('user-1');
      expect(recsConfirmed, isNotEmpty);
      expect(recsConfirmed.first.room.id, 'room-1');

      // Reconcile after check-in -> completed still feeds recommendations and analytics.
      final id = viewModel.bookings.single.id;
      await viewModel.checkIn(id, now: pastStart);
      await viewModel.reconcileBookings(
        now: pastEnd.add(const Duration(minutes: 5)),
      );
      expect(
          (await localDb.getBookingById(id))?.status, BookingStatus.completed);

      final recsCompleted = await RecommendationService(localDatabase: localDb)
          .getRecommendedRooms('user-1');
      expect(recsCompleted, isNotEmpty);
      expect(recsCompleted.first.room.id, 'room-1');

      final util =
          await AnalyticsService(localDatabase: localDb).getRoomUtilization(
        startDate: pastStart.subtract(const Duration(hours: 1)),
        endDate: pastEnd.add(const Duration(hours: 1)),
      );
      expect(util['Boardroom Alpha'], greaterThan(0));

      // Create a second past booking in room-2 and let it miss check-in -> noShow raises predictor risk.
      final past2Start = DateTime(2026, 6, 16, 10, 0);
      await viewModel.createBooking(
        roomId: 'room-2',
        start: past2Start,
        end: past2Start.add(const Duration(hours: 1)),
        title: 'Past Missed Meeting',
      );
      await viewModel.reconcileBookings(
        now: past2Start.add(const Duration(minutes: 30)),
      );

      final future = DateTime.now().add(const Duration(days: 10));
      final risk = await NoShowPredictor(localDatabase: localDb).predictRisk(
        aBooking(
          id: 'b-future',
          roomId: 'room-1',
          userId: 'user-1',
          startTime: future,
          endTime: future.add(const Duration(hours: 1)),
        ),
      );
      expect(risk.factors, contains(contains('High historical no-show rate')));
    });
  });
}
