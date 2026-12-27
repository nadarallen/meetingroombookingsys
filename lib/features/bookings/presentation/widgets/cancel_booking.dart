import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/models/booking.dart' as db;
import '../../../../core/utils/formatters.dart';
import '../viewmodels/booking_view_model.dart';

/// Asks first, then cancels. Returns true when the booking was cancelled.
Future<bool> confirmAndCancelBooking(
  BuildContext context,
  db.Booking booking, {
  String? roomName,
}) async {
  final vm = context.read<BookingViewModel>();
  final messenger = ScaffoldMessenger.of(context);
  final roomLabel = roomName ?? 'This room';
  final timeLabel = formatDayTime(context, booking.startTime);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Cancel booking?'),
      content: Text(
        '$roomLabel on $timeLabel will be cancelled and the room '
        'freed for others.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep booking'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          child: const Text('Cancel booking'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;

  final success = await vm.cancelBooking(booking.id);
  final message = success
      ? vm.infoMessage ?? 'Booking cancelled'
      : vm.error ?? 'Unable to cancel booking.';
  vm.clearMessages();
  messenger.showSnackBar(SnackBar(content: Text(message)));
  return success;
}
