import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/local_database.dart';
import '../viewmodels/auth_view_model.dart';

/// Checks for unsent local bookings, confirms with the user if any exist, and
/// signs out via [AuthViewModel].
Future<void> confirmAndSignOut(BuildContext context) async {
  final db = context.read<LocalDatabase?>();
  final auth = context.read<AuthViewModel>();
  final pending = db == null ? const [] : await db.getPendingBookings();
  if (!context.mounted) return;

  if (pending.isNotEmpty) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Unsent bookings'),
        content: Text(
          'You have ${pending.length} booking(s) waiting to be sent. '
          'Signing out removes them from this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
  }

  await auth.logout();
}
