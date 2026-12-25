import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/booking.dart' as db;
import '../../../../core/database/models/room.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../shared/widgets/app_error.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../../shared/widgets/status_badge.dart';
import '../viewmodels/booking_view_model.dart';
import '../widgets/booking_form.dart';
import '../widgets/cancel_booking.dart';
import '../widgets/check_in_control.dart';

class EditBookingPage extends StatefulWidget {
  const EditBookingPage({
    super.key,
    required this.booking,
    this.clock = DateTime.now,
  });

  final db.Booking booking;
  final DateTime Function() clock;

  @override
  State<EditBookingPage> createState() => _EditBookingPageState();
}

class _EditBookingPageState extends State<EditBookingPage> {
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

  /// Ended, cancelled and other closed bookings cannot be changed.
  bool get _readOnly {
    final booking = widget.booking;
    final open = booking.status == db.BookingStatus.pending ||
        booking.status == db.BookingStatus.confirmed;
    return !open || !booking.endTime.isAfter(widget.clock());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_readOnly ? 'Booking' : 'Edit Booking'),
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final rooms = _rooms;
    if (_failed) {
      return AppError(message: 'Unable to load rooms.', onRetry: _loadRooms);
    }
    if (rooms == null) return const AppLoading(message: 'Loading booking...');
    if (rooms.isEmpty) {
      return const EmptyState(
        icon: Icons.meeting_room_outlined,
        title: 'No rooms available.',
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return BookingForm(
      rooms: rooms,
      booking: widget.booking,
      readOnly: _readOnly,
      clock: widget.clock,
      submitLabel: 'Save Changes',
      submitIcon: Icons.save,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusBadge.booking(widget.booking),
          const SizedBox(height: AppSpacing.sm),
          CheckInControl(booking: widget.booking, clock: widget.clock),
        ],
      ),
      footer: _readOnly
          ? null
          : OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
              onPressed: () async {
                final navigator = Navigator.of(context);
                if (await confirmAndCancelBooking(context, widget.booking)) {
                  navigator.pop(true);
                }
              },
              icon: const Icon(Icons.event_busy),
              label: const Text('Cancel booking'),
            ),
      onSubmit: (room, start, end, title, notes) async {
        final messenger = ScaffoldMessenger.of(context);
        final navigator = Navigator.of(context);
        final vm = context.read<BookingViewModel>();
        final success = await vm.updateBooking(
          bookingId: widget.booking.id,
          roomId: room.id,
          start: start,
          end: end,
          title: title,
          notes: notes,
        );
        if (!context.mounted) return;

        final message = success
            ? vm.infoMessage ?? 'Booking updated successfully.'
            : vm.error ?? 'Unable to update booking.';
        vm.clearMessages();
        messenger
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(message)));
        if (success) navigator.pop(true);
      },
    );
  }
}
