import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/utils/site_time.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/room.dart';

class AdminRoomsTab extends StatefulWidget {
  const AdminRoomsTab({super.key});

  @override
  State<AdminRoomsTab> createState() => _AdminRoomsTabState();
}

class _AdminRoomsTabState extends State<AdminRoomsTab> {
  List<Room> _rooms = [];
  List<Room> _filteredRooms = [];
  bool _loading = false;
  String _searchQuery = '';
  String _selectedStatus = 'All';
  final Set<String> _selectedRooms = {};

  @override
  void initState() {
    super.initState();
    _loadRooms();
  }

  Future<void> _loadRooms() async {
    setState(() => _loading = true);
    try {
      final localDatabase = context.read<LocalDatabase>();
      final rooms = await localDatabase.getRooms();
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        _applyFilters();
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to load rooms.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _applyFilters() {
    _filteredRooms = _rooms.where((room) {
      final matchesSearch = _searchQuery.isEmpty ||
          room.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          room.location.toLowerCase().contains(_searchQuery.toLowerCase());

      final matchesStatus = _selectedStatus == 'All' ||
          (_selectedStatus == 'Active' && room.isActive) ||
          (_selectedStatus == 'Inactive' && !room.isActive);

      return matchesSearch && matchesStatus;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        _buildFilters(colorScheme),
        if (_selectedRooms.isNotEmpty) _buildBulkActions(colorScheme),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _filteredRooms.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.meeting_room_outlined,
                              size: 64, color: colorScheme.onSurfaceVariant),
                          const SizedBox(height: 16),
                          const Text('No rooms found'),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _filteredRooms.length,
                      itemBuilder: (context, index) {
                        final room = _filteredRooms[index];
                        return _RoomCard(
                          room: room,
                          isSelected: _selectedRooms.contains(room.id),
                          onToggleSelection: () =>
                              _toggleRoomSelection(room.id),
                          onToggleActive: () => _toggleRoomActive(room),
                          onViewStats: () => _viewRoomStats(room),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildFilters(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        children: [
          TextField(
            decoration: const InputDecoration(
              hintText: 'Search rooms...',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              setState(() {
                _searchQuery = value;
                _applyFilters();
              });
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedStatus,
                  decoration: const InputDecoration(
                    labelText: 'Status',
                    border: OutlineInputBorder(),
                  ),
                  items: ['All', 'Active', 'Inactive']
                      .map((status) => DropdownMenuItem(
                            value: status,
                            child: Text(status),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _selectedStatus = value;
                      _applyFilters();
                    });
                  },
                ),
              ),
              const SizedBox(width: 16),
              Text('${_filteredRooms.length} rooms'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBulkActions(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        border: Border(bottom: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            '${_selectedRooms.length} selected',
            style: TextStyle(color: colorScheme.onPrimaryContainer),
          ),
          TextButton.icon(
            onPressed: _selectedRooms.isNotEmpty ? _activateSelected : null,
            icon: const Icon(Icons.check_circle),
            label: const Text('Activate'),
          ),
          TextButton.icon(
            onPressed: _selectedRooms.isNotEmpty ? _deactivateSelected : null,
            icon: const Icon(Icons.cancel),
            label: const Text('Deactivate'),
          ),
          TextButton.icon(
            onPressed: _selectedRooms.isNotEmpty ? _clearSelection : null,
            icon: const Icon(Icons.clear),
            label: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  void _toggleRoomSelection(String roomId) {
    setState(() {
      if (_selectedRooms.contains(roomId)) {
        _selectedRooms.remove(roomId);
      } else {
        _selectedRooms.add(roomId);
      }
    });
  }

  Future<void> _toggleRoomActive(Room room) async {
    try {
      final syncManager = context.read<DatabaseSyncManager>();
      final updatedRoom = room.copyWith(isActive: !room.isActive);
      await syncManager.upsertRoom(updatedRoom);
      await _loadRooms();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${room.name} ${updatedRoom.isActive ? 'activated' : 'deactivated'}.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to update room.')),
        );
      }
    }
  }

  void _viewRoomStats(Room room) {
    showDialog(
      context: context,
      builder: (context) => _RoomStatsDialog(room: room),
    );
  }

  Future<void> _activateSelected() async => _bulkUpdateStatus(true);

  Future<void> _deactivateSelected() async => _bulkUpdateStatus(false);

  Future<void> _bulkUpdateStatus(bool isActive) async {
    try {
      final syncManager = context.read<DatabaseSyncManager>();
      final count = _selectedRooms.length;
      for (final roomId in _selectedRooms) {
        final room = _rooms.firstWhere((r) => r.id == roomId);
        await syncManager.upsertRoom(room.copyWith(isActive: isActive));
      }
      await _loadRooms();
      setState(() => _selectedRooms.clear());

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$count rooms ${isActive ? 'activated' : 'deactivated'}.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to update selected rooms.')),
        );
      }
    }
  }

  void _clearSelection() {
    setState(() => _selectedRooms.clear());
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({
    required this.room,
    required this.isSelected,
    required this.onToggleSelection,
    required this.onToggleActive,
    required this.onViewStats,
  });

  final Room room;
  final bool isSelected;
  final VoidCallback onToggleSelection;
  final VoidCallback onToggleActive;
  final VoidCallback onViewStats;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Checkbox(
          value: isSelected,
          onChanged: (_) => onToggleSelection(),
        ),
        title: Text(room.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (room.location.isNotEmpty) Text('Location: ${room.location}'),
            Text('Capacity: ${room.capacity}'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                Chip(
                  label: Text(room.isActive ? 'Active' : 'Inactive'),
                  backgroundColor: room.isActive
                      ? colorScheme.primaryContainer
                      : colorScheme.errorContainer,
                  labelStyle: TextStyle(
                    color: room.isActive
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onErrorContainer,
                  ),
                ),
                if (room.latitude != null && room.longitude != null)
                  Chip(
                    label: const Text('Mapped'),
                    backgroundColor: colorScheme.secondaryContainer,
                    labelStyle:
                        TextStyle(color: colorScheme.onSecondaryContainer),
                  ),
              ],
            ),
          ],
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'Room actions',
          onSelected: (value) {
            switch (value) {
              case 'active':
                onToggleActive();
                break;
              case 'stats':
                onViewStats();
                break;
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'active',
              child: Row(
                children: [
                  Icon(room.isActive ? Icons.cancel : Icons.check_circle),
                  const SizedBox(width: 8),
                  Text(room.isActive ? 'Deactivate' : 'Activate'),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'stats',
              child: Row(
                children: [
                  Icon(Icons.analytics),
                  SizedBox(width: 8),
                  Text('View Stats'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoomStatsDialog extends StatelessWidget {
  const _RoomStatsDialog({required this.room});

  final Room room;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('${room.name} Statistics'),
      content: FutureBuilder<Map<String, dynamic>>(
        future: _getRoomStats(context),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const SizedBox(
              height: 80,
              child: Center(child: CircularProgressIndicator()),
            );
          }

          if (snapshot.hasError) {
            return const Text('Unable to load room statistics.');
          }

          final stats = snapshot.data!;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _StatRow('Total Bookings', '${stats['totalBookings']}'),
              _StatRow('This Month', '${stats['monthBookings']}'),
              _StatRow('Utilization Rate', '${stats['utilizationRate']}%'),
              _StatRow('Average Duration', '${stats['avgDuration']} min'),
              _StatRow('Peak Hour', '${stats['peakHour']}:00'),
            ],
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Future<Map<String, dynamic>> _getRoomStats(BuildContext context) async {
    final localDatabase = context.read<LocalDatabase>();
    final settings = context.read<DatabaseSyncManager>().appSettings;
    final now = DateTime.now();
    final wallNow = toSiteWallTime(now, settings);
    final monthStart = fromSiteWallTime(
      DateTime.utc(wallNow.year, wallNow.month, 1),
      settings,
    );

    final allBookings = await localDatabase.getBookings();
    final roomBookings = allBookings.where((b) => b.roomId == room.id).toList();
    final monthBookings =
        roomBookings.where((b) => b.startTime.isAfter(monthStart)).length;

    final totalDuration = roomBookings.fold(
        0, (sum, b) => sum + b.endTime.difference(b.startTime).inMinutes);
    final avgDuration = roomBookings.isNotEmpty
        ? (totalDuration / roomBookings.length).round()
        : 0;

    final hourCounts = List.generate(24, (_) => 0);
    for (final booking in roomBookings) {
      hourCounts[toSiteWallTime(booking.startTime, settings).hour]++;
    }
    final maxCount = hourCounts.reduce((a, b) => a > b ? a : b);
    final peakHour = maxCount > 0 ? hourCounts.indexOf(maxCount) : 9;

    final daysInMonth = wallNow.day;
    final utilizationRate =
        daysInMonth > 0 ? (monthBookings / daysInMonth * 100).round() : 0;

    return {
      'totalBookings': roomBookings.length,
      'monthBookings': monthBookings,
      'utilizationRate': utilizationRate,
      'avgDuration': avgDuration,
      'peakHour': peakHour,
    };
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text(value),
        ],
      ),
    );
  }
}
