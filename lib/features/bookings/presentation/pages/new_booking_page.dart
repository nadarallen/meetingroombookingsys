import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/room.dart';
import '../../../../shared/widgets/app_error.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../viewmodels/booking_view_model.dart';
import '../widgets/booking_form.dart';

class NewBookingPage extends StatefulWidget {
  const NewBookingPage({super.key, this.initialRoomId, this.clock});

  /// Preselected room, from `/bookings/new?roomId=`.
  final String? initialRoomId;

  /// Optional clock override passed to [BookingForm] (for testing).
  final DateTime Function()? clock;

  @override
  State<NewBookingPage> createState() => _NewBookingPageState();
}

class _NewBookingPageState extends State<NewBookingPage> {
  List<Room>? _rooms;
  bool _failed = false;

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
      appBar: AppBar(title: const Text('New Booking')),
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
      clock: widget.clock ?? DateTime.now,
      submitLabel: 'Create Booking',
      submitIcon: Icons.check,
      onSubmit: (room, start, end, title, notes) async {
        final messenger = ScaffoldMessenger.of(context);
        final navigator = Navigator.of(context);
        final vm = context.read<BookingViewModel>();
        final success = await vm.createBooking(
          roomId: room.id,
          start: start,
          end: end,
          title: title,
          notes: notes,
        );
        if (!context.mounted) return;

        final message = success
            ? vm.infoMessage ?? 'Booking created.'
            : vm.error ?? 'Unable to create booking.';
        vm.clearMessages();
        messenger
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(message)));
        if (success) navigator.pop(true);
      },
    );
  }
}
