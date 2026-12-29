import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/booking.dart' as db;
import '../../../../core/database/models/room.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/app_error.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../viewmodels/booking_view_model.dart';
import '../widgets/booking_form.dart';

class NewBookingPage extends StatefulWidget {
  const NewBookingPage({
    super.key,
    this.initialRoomId,
    this.initialStart,
    this.clock,
  });

  /// Preselected room, from `/bookings/new?roomId=`.
  final String? initialRoomId;

  /// Preselected start time, from `/bookings/new?start=`.
  final DateTime? initialStart;

  /// Optional clock override passed to [BookingForm] (for testing).
  final DateTime Function()? clock;

  @override
  State<NewBookingPage> createState() => _NewBookingPageState();
}

class _NewBookingPageState extends State<NewBookingPage> {
  List<Room>? _rooms;
  bool _failed = false;
  int _conflictCount = 0;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadRooms);
  }

  Future<void> _loadRooms() async {
    if (!mounted) return;
    setState(() => _failed = false);
    try {
      final rooms = await context.read<LocalDatabase>().getRooms();
      if (mounted) setState(() => _rooms = rooms);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New booking')),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final rooms = _rooms;
    if (_failed) {
      return AppError(message: 'Unable to load rooms.', onRetry: _loadRooms);
    }
    if (rooms == null) return const AppLoading(message: 'Loading rooms...');
    if (rooms.isEmpty) {
      return EmptyState(
        icon: Icons.meeting_room_outlined,
        title: 'Please add rooms before creating bookings.',
        action: GoRouter.maybeOf(context) == null
            ? null
            : OutlinedButton(
                onPressed: () => context.go('/rooms'),
                child: const Text('View rooms'),
              ),
      );
    }
    return BookingForm(
      rooms: rooms,
      initialRoomId: widget.initialRoomId,
      initialStart: widget.initialStart,
      conflictCount: _conflictCount,
      clock: widget.clock ?? DateTime.now,
      submitLabel: 'Create booking',
      submitIcon: Icons.check,
      onSubmit: (room, start, end, title, notes) async {
        final messenger = ScaffoldMessenger.of(context);
        final navigator = Navigator.of(context);
        final router = GoRouter.maybeOf(context);
        final vm = context.read<BookingViewModel>();
        final success = await vm.createBooking(
          roomId: room.id,
          start: start,
          end: end,
          title: title,
          notes: notes,
        );
        if (!context.mounted) return;

        if (!success && vm.lastErrorWasConflict) {
          vm.clearMessages();
          setState(() => _conflictCount++);
          return;
        }

        String message;
        SnackBarAction? action;
        if (success) {
          if (vm.infoMessage != null) {
            message = vm.infoMessage!;
          } else if (vm.bookings.any((b) =>
              b.roomId == room.id &&
              b.startTime == start &&
              b.status == db.BookingStatus.pending)) {
            message = 'Sent for approval';
          } else {
            final now = (widget.clock ?? DateTime.now)();
            final settings = context.read<DatabaseSyncManager>().appSettings;
            final dayStr =
                formatDay(start, now: now, settings: settings).toLowerCase();
            final timeStr = formatTime(context, start, settings: settings);
            message = 'Booked: ${room.name}, $dayStr $timeStr';
            if (router != null) {
              action = SnackBarAction(
                label: 'View',
                onPressed: () => router.go('/bookings'),
              );
            }
          }
        } else {
          message = vm.error ?? 'Unable to create booking.';
        }
        vm.clearMessages();
        messenger
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(message), action: action));
        if (success) navigator.pop(true);
      },
    );
  }
}
