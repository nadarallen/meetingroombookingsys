import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/app_user.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';

class AdminBookingsTab extends StatefulWidget {
  const AdminBookingsTab({super.key});

  @override
  State<AdminBookingsTab> createState() => _AdminBookingsTabState();
}

class _AdminBookingsTabState extends State<AdminBookingsTab> {
  List<Booking> _bookings = [];
  Map<String, Room> _roomsById = {};
  Map<String, AppUser> _usersById = {};
  bool _loading = false;
  String? _error;
  String _searchQuery = '';
  String _selectedFilter = 'All';
  bool _approvalMode = false;

  static const _filterOptions = <String>[
    'All',
    'pending',
    'confirmed',
    'cancelled',
    'rejected',
    'completed',
    'noShow',
    'Failed sync',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refreshCloud = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final syncManager = context.read<DatabaseSyncManager?>();
      if (refreshCloud && syncManager != null) {
        try {
          await syncManager.syncFromCloud();
        } catch (_) {
          // Keep cached data if offline.
        }
      }
      final localDatabase = context.read<LocalDatabase>();
      final bookings = await localDatabase.getBookings();
      final rooms = await localDatabase.getRooms();
      final users = await localDatabase.getUsers();
      bookings.sort((a, b) => b.startTime.compareTo(a.startTime));

      if (!mounted) return;
      setState(() {
        _bookings = bookings;
        _roomsById = {for (final r in rooms) r.id: r};
        _usersById = {for (final u in users) u.id: u};
        _approvalMode = syncManager?.appSettings.confirmationMode ==
            ConfirmationMode.approval;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to load bookings.');
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  List<Booking> get _filteredBookings {
    final query = _searchQuery.trim().toLowerCase();
    return _bookings.where((booking) {
      if (_selectedFilter == 'Failed sync') {
        if (booking.syncStatus != SyncStatus.failed) return false;
      } else if (_selectedFilter != 'All' &&
          booking.status.name != _selectedFilter) {
        return false;
      }

      if (query.isEmpty) return true;
      final roomName = (_roomsById[booking.roomId]?.name ?? '').toLowerCase();
      final user = _usersById[booking.userId];
      final userLabel =
          (user?.displayName ?? user?.email ?? booking.userId).toLowerCase();
      final title = (booking.title ?? '').toLowerCase();
      return title.contains(query) ||
          roomName.contains(query) ||
          userLabel.contains(query);
    }).toList();
  }

  Future<void> _updateStatus(Booking booking, BookingStatus nextStatus) async {
    try {
      final syncManager = context.read<DatabaseSyncManager>();
      await syncManager.updateBookingStatus(booking.id, nextStatus);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Booking marked ${nextStatus.name}.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to update booking status.')),
        );
      }
    }
  }

  Future<void> _confirmCancel(Booking booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel Booking'),
        content: const Text('Cancel this booking as administrator?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Cancel Booking'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _updateStatus(booking, BookingStatus.cancelled);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final items = _filteredBookings;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            border:
                Border(bottom: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(
                        hintText: 'Search bookings, rooms, users...',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Refresh bookings',
                    onPressed:
                        _loading ? null : () => _load(refreshCloud: true),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedFilter,
                      decoration: const InputDecoration(
                        labelText: 'Filter',
                        border: OutlineInputBorder(),
                      ),
                      items: _filterOptions
                          .map((opt) => DropdownMenuItem(
                                value: opt,
                                child: Text(opt),
                              ))
                          .toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _selectedFilter = value);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text('${items.length} bookings'),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.error_outline,
                              size: 48, color: colorScheme.error),
                          const SizedBox(height: 12),
                          Text(_error!),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    )
                  : items.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.event_note_outlined,
                                  size: 56,
                                  color: colorScheme.onSurfaceVariant),
                              const SizedBox(height: 12),
                              const Text('No bookings found'),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: items.length,
                          itemBuilder: (context, index) {
                            final booking = items[index];
                            final roomName = _roomsById[booking.roomId]?.name ??
                                booking.roomId;
                            final user = _usersById[booking.userId];
                            final userName =
                                user?.displayName?.isNotEmpty == true
                                    ? user!.displayName!
                                    : (user?.email ?? booking.userId);
                            final canApproveReject = _approvalMode &&
                                booking.status == BookingStatus.pending &&
                                booking.syncStatus != SyncStatus.failed;
                            final canCancel =
                                booking.status == BookingStatus.pending ||
                                    booking.status == BookingStatus.confirmed;
                            final isFailed =
                                booking.syncStatus == SyncStatus.failed;

                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            (booking.title ?? '')
                                                    .trim()
                                                    .isNotEmpty
                                                ? booking.title!
                                                : 'Booked',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium,
                                          ),
                                        ),
                                        Chip(
                                          label: Text(booking.status.name),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text('$roomName • $userName'),
                                    Text(
                                      '${_formatShort(booking.startTime)} – ${_formatShort(booking.endTime)}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                    if (isFailed) ...[
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: colorScheme.errorContainer,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          booking.lastSyncError != null
                                              ? 'Sync failed (${booking.lastSyncError})'
                                              : 'Sync failed',
                                          style: TextStyle(
                                            color: colorScheme.onErrorContainer,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ],
                                    if (canApproveReject || canCancel) ...[
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        children: [
                                          if (canApproveReject) ...[
                                            FilledButton.tonalIcon(
                                              onPressed: () => _updateStatus(
                                                booking,
                                                BookingStatus.confirmed,
                                              ),
                                              icon: const Icon(Icons.check),
                                              label: const Text('Approve'),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: () => _updateStatus(
                                                booking,
                                                BookingStatus.rejected,
                                              ),
                                              icon: const Icon(Icons.close),
                                              label: const Text('Reject'),
                                            ),
                                          ],
                                          if (canCancel)
                                            TextButton.icon(
                                              onPressed: () =>
                                                  _confirmCancel(booking),
                                              icon: const Icon(
                                                  Icons.cancel_outlined),
                                              label: const Text('Cancel'),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
        ),
      ],
    );
  }

  String _formatShort(DateTime value) {
    final local = value.toLocal();
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$m-$d $hh:$mm';
  }
}
