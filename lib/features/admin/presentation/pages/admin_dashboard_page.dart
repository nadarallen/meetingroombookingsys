import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/firestore_service.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/app_user.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';
import '../../../../features/auth/presentation/viewmodels/auth_view_model.dart';
import 'admin_analytics_page.dart';
import 'broadcast_notification_page.dart';
import 'user_management_page.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key, this.initialTab = overviewTab});

  static const int overviewTab = 0;
  static const int roomsTab = 1;
  static const int bookingsTab = 2;
  static const int usersTab = 3;
  static const int analyticsTab = 4;
  static const int settingsTab = 5;

  final int initialTab;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 5),
    );
  }

  @override
  void didUpdateWidget(covariant AdminDashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      final target = widget.initialTab.clamp(0, 5);
      if (_tabController.index != target) {
        _tabController.index = target;
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final user = auth.user;
    final colorScheme = Theme.of(context).colorScheme;

    if (user == null || !user.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin Dashboard')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.admin_panel_settings,
                  size: 64,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Access Denied',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'You need admin privileges to access this page.',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Dashboard'),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.dashboard), text: 'Overview'),
            Tab(icon: Icon(Icons.meeting_room), text: 'Rooms'),
            Tab(icon: Icon(Icons.event_note), text: 'Bookings'),
            Tab(icon: Icon(Icons.people), text: 'Users'),
            Tab(icon: Icon(Icons.analytics), text: 'Analytics'),
            Tab(icon: Icon(Icons.settings), text: 'Settings'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _OverviewTab(
            onViewAnalytics: () =>
                _tabController.animateTo(AdminDashboardPage.analyticsTab),
            onSendBroadcast: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const BroadcastNotificationPage(),
                ),
              );
            },
          ),
          _RoomsTab(),
          _BookingsTab(),
          const UserManagementPage(),
          const AdminAnalyticsPage(),
          _SettingsTab(),
        ],
      ),
    );
  }
}

class _OverviewTab extends StatefulWidget {
  const _OverviewTab({
    required this.onViewAnalytics,
    required this.onSendBroadcast,
  });

  final VoidCallback onViewAnalytics;
  final VoidCallback onSendBroadcast;

  @override
  State<_OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<_OverviewTab> {
  late Future<Map<String, dynamic>> _metricsFuture;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _metricsFuture = _getOverviewMetrics();
    }
  }

  void _reload() {
    setState(() {
      _metricsFuture = _getOverviewMetrics();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final settings =
        context.read<DatabaseSyncManager?>()?.appSettingsListenable;
    if (settings == null) return _buildMetrics(colorScheme, false);
    return ValueListenableBuilder<AppSettings>(
      valueListenable: settings,
      builder: (context, value, _) => _buildMetrics(
        colorScheme,
        value.confirmationMode == ConfirmationMode.approval,
      ),
    );
  }

  Widget _buildMetrics(ColorScheme colorScheme, bool isApprovalMode) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _metricsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.error_outline, size: 56, color: colorScheme.error),
                  const SizedBox(height: 16),
                  const Text(
                    'Unable to load overview metrics.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: _reload,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        }

        final metrics = snapshot.data!;
        final cards = <Widget>[
          _MetricCard(
            title: 'Today\'s Bookings',
            value: '${metrics['todayBookings']}',
            icon: Icons.event,
            color: colorScheme.primary,
          ),
          _MetricCard(
            title: 'This Week',
            value: '${metrics['weekBookings']}',
            icon: Icons.calendar_view_week,
            color: colorScheme.secondary,
          ),
          _MetricCard(
            title: 'This Month',
            value: '${metrics['monthBookings']}',
            icon: Icons.calendar_month,
            color: colorScheme.tertiary,
          ),
          _MetricCard(
            title: 'Active Users',
            value: '${metrics['activeUsers']}',
            icon: Icons.people,
            color: colorScheme.primary,
          ),
          _MetricCard(
            title: 'Room Utilization',
            value: '${metrics['roomUtilization']}%',
            icon: Icons.meeting_room,
            color: colorScheme.secondary,
          ),
          if (isApprovalMode)
            _MetricCard(
              title: 'Pending Approvals',
              value: '${metrics['pendingApprovals']}',
              icon: Icons.pending_actions,
              color: colorScheme.error,
            ),
        ];

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'System Overview',
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 560 ? 3 : 2;
                  final spacing = 12.0;
                  final itemWidth =
                      (constraints.maxWidth - spacing * (columns - 1)) /
                          columns;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final card in cards)
                        SizedBox(width: itemWidth, child: card),
                    ],
                  );
                },
              ),
              const SizedBox(height: 24),
              Text(
                'Quick Actions',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  ElevatedButton.icon(
                    onPressed: widget.onViewAnalytics,
                    icon: const Icon(Icons.analytics),
                    label: const Text('View Analytics'),
                  ),
                  ElevatedButton.icon(
                    onPressed: widget.onSendBroadcast,
                    icon: const Icon(Icons.notifications),
                    label: const Text('Send Broadcast'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<Map<String, dynamic>> _getOverviewMetrics() async {
    final localDatabase = context.read<LocalDatabase>();
    final syncManager = context.read<DatabaseSyncManager?>();
    final settings = syncManager?.appSettings ?? AppSettings.defaults();
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = todayStart.add(const Duration(days: 1));
    final weekStart = todayStart.subtract(Duration(days: now.weekday - 1));
    final monthStart = DateTime(now.year, now.month, 1);

    final allBookings = await localDatabase.getBookings();
    final todayBookingsList = allBookings
        .where((b) =>
            !b.startTime.isBefore(todayStart) && b.startTime.isBefore(todayEnd))
        .toList();
    final weekBookings = allBookings
        .where((b) =>
            !b.startTime.isBefore(weekStart) &&
            b.startTime.isBefore(weekStart.add(const Duration(days: 7))))
        .length;
    final monthBookings = allBookings
        .where((b) =>
            !b.startTime.isBefore(monthStart) &&
            b.startTime.isBefore(DateTime(now.year, now.month + 1, 1)))
        .length;

    final users = await localDatabase.getUsers();
    final activeUsers = users.where((u) => u.isActive).length;

    final rooms = await localDatabase.getRooms();
    final activeRoomCount = rooms.where((r) => r.isActive).length;
    final openMinutesPerRoom =
        ((settings.businessEndHour - settings.businessStartHour).clamp(1, 24)) *
            60;
    final todayBookedMinutes = todayBookingsList
        .where((b) =>
            b.status == BookingStatus.confirmed ||
            b.status == BookingStatus.completed)
        .fold<int>(
            0, (sum, b) => sum + b.endTime.difference(b.startTime).inMinutes);
    final totalOpenMinutes = activeRoomCount * openMinutesPerRoom;
    final roomUtilization = totalOpenMinutes > 0
        ? (todayBookedMinutes / totalOpenMinutes * 100).round().clamp(0, 100)
        : 0;

    final pendingApprovals =
        allBookings.where((b) => b.status == BookingStatus.pending).length;

    return {
      'todayBookings': todayBookingsList.length,
      'weekBookings': weekBookings,
      'monthBookings': monthBookings,
      'activeUsers': activeUsers,
      'roomUtilization': roomUtilization,
      'pendingApprovals': pendingApprovals,
    };
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 28, color: color),
            const SizedBox(height: 8),
            Text(
              value,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoomsTab extends StatefulWidget {
  @override
  State<_RoomsTab> createState() => _RoomsTabState();
}

class _RoomsTabState extends State<_RoomsTab> {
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
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1);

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
      hourCounts[booking.startTime.hour]++;
    }
    final maxCount = hourCounts.reduce((a, b) => a > b ? a : b);
    final peakHour = maxCount > 0 ? hourCounts.indexOf(maxCount) : 9;

    final daysInMonth = now.day;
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

class _BookingsTab extends StatefulWidget {
  @override
  State<_BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<_BookingsTab> {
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
      builder: (context) => AlertDialog(
        title: const Text('Cancel Booking'),
        content: const Text('Cancel this booking as administrator?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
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
                            // A failed-sync row never reached the server, so
                            // there is nothing there to approve.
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
                                            booking.title?.isNotEmpty == true
                                                ? booking.title!
                                                : 'Untitled Booking',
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

class _SettingsTab extends StatefulWidget {
  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _startHourController;
  late final TextEditingController _endHourController;
  late final TextEditingController _maxMinutesController;
  late final TextEditingController _horizonDaysController;
  late final TextEditingController _checkInWindowController;
  late final TextEditingController _reminderController;

  ConfirmationMode _confirmationMode = ConfirmationMode.autoConfirmCheckIn;
  int _slotSizeMinutes = 15;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _startHourController = TextEditingController();
    _endHourController = TextEditingController();
    _maxMinutesController = TextEditingController();
    _horizonDaysController = TextEditingController();
    _checkInWindowController = TextEditingController();
    _reminderController = TextEditingController();
    _loadSettings();
  }

  @override
  void dispose() {
    _startHourController.dispose();
    _endHourController.dispose();
    _maxMinutesController.dispose();
    _horizonDaysController.dispose();
    _checkInWindowController.dispose();
    _reminderController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    setState(() => _loading = true);
    AppSettings settings = context.read<DatabaseSyncManager?>()?.appSettings ??
        AppSettings.defaults();
    try {
      final firestoreService = context.read<FirestoreService?>();
      if (firestoreService != null) {
        settings = await firestoreService.fetchAppSettings();
      }
    } catch (_) {
      // Keep cached/default settings when offline.
    }
    if (!mounted) return;
    setState(() {
      _confirmationMode = settings.confirmationMode;
      _slotSizeMinutes = settings.slotSizeMinutes;
      _startHourController.text = '${settings.businessStartHour}';
      _endHourController.text = '${settings.businessEndHour}';
      _maxMinutesController.text = '${settings.maxBookingMinutes}';
      _horizonDaysController.text = '${settings.bookingHorizonDays}';
      _checkInWindowController.text = '${settings.checkInWindowMinutes}';
      _reminderController.text = '${settings.reminderMinutesBefore}';
      _loading = false;
    });
  }

  Future<void> _saveSettings() async {
    if (!_formKey.currentState!.validate()) return;

    final startHour = int.parse(_startHourController.text.trim());
    final endHour = int.parse(_endHourController.text.trim());
    if (endHour <= startHour) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Closing hour must be after opening hour.')),
      );
      return;
    }

    final updated = AppSettings(
      businessStartHour: startHour,
      businessEndHour: endHour,
      maxBookingMinutes: int.parse(_maxMinutesController.text.trim()),
      bookingHorizonDays: int.parse(_horizonDaysController.text.trim()),
      slotSizeMinutes: _slotSizeMinutes,
      confirmationMode: _confirmationMode,
      checkInWindowMinutes: int.parse(_checkInWindowController.text.trim()),
      reminderMinutesBefore: int.parse(_reminderController.text.trim()),
      updatedAt: DateTime.now().toUtc(),
    );

    setState(() => _saving = true);
    try {
      final syncManager = context.read<DatabaseSyncManager?>();
      final firestoreService = context.read<FirestoreService?>();
      if (syncManager != null) {
        await syncManager.updateAppSettings(updated);
      } else if (firestoreService != null) {
        await firestoreService.upsertAppSettings(updated);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Settings saved.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to save settings.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  String? _intValidator(String? value, int min, int max, String label) {
    final parsed = int.tryParse((value ?? '').trim());
    if (parsed == null || parsed < min || parsed > max) {
      return '$label must be between $min and $max';
    }
    return null;
  }

  Future<void> _seedSampleRooms() async {
    final syncManager = context.read<DatabaseSyncManager?>();
    if (syncManager == null) return;
    final sample = [
      Room(
        id: 'sample-boardroom',
        name: 'Executive Boardroom',
        capacity: 16,
        location: 'Main Building - Floor 5',
        description: '4K displays and video conferencing',
      ),
      Room(
        id: 'sample-huddle',
        name: 'Huddle Pod',
        capacity: 4,
        location: 'Main Building - Floor 2',
        description: 'Quick team sync space',
      ),
    ];
    for (final room in sample) {
      await syncManager.upsertRoom(room);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added ${sample.length} sample rooms.')),
      );
    }
  }

  Future<void> _clearLocalDatabase() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Local Database'),
        content: const Text(
          'Clear cached rooms, bookings, users, and amenities on this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<LocalDatabase>().clear();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Local database cleared.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Booking Policy (settings/app)',
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<ConfirmationMode>(
              initialValue: _confirmationMode,
              decoration: const InputDecoration(
                labelText: 'Confirmation mode',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: ConfirmationMode.autoConfirmCheckIn,
                  child: Text('Auto-confirm + check-in'),
                ),
                DropdownMenuItem(
                  value: ConfirmationMode.approval,
                  child: Text('Admin approval'),
                ),
                DropdownMenuItem(
                  value: ConfirmationMode.autoConfirmOnly,
                  child: Text('Auto-confirm only'),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _confirmationMode = value);
                }
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _startHourController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Open hour (0-23)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => _intValidator(v, 0, 23, 'Open hour'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _endHourController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Close hour (1-24)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => _intValidator(v, 1, 24, 'Close hour'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _maxMinutesController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Max booking (min)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        _intValidator(v, 15, 1440, 'Max booking minutes'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _horizonDaysController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Booking horizon (days)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        _intValidator(v, 1, 365, 'Booking horizon'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: [15, 30, 60].contains(_slotSizeMinutes)
                  ? _slotSizeMinutes
                  : 15,
              decoration: const InputDecoration(
                labelText: 'Slot size (minutes)',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 15, child: Text('15 minutes')),
                DropdownMenuItem(value: 30, child: Text('30 minutes')),
                DropdownMenuItem(value: 60, child: Text('60 minutes')),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _slotSizeMinutes = value);
                }
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _checkInWindowController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Check-in window (min)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        _intValidator(v, 5, 60, 'Check-in window'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _reminderController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Reminder lead (min)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => _intValidator(v, 5, 120, 'Reminder lead'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _saving ? null : _saveSettings,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(_saving ? 'Saving...' : 'Save Settings'),
            ),
            if (kDebugMode) ...[
              const SizedBox(height: 32),
              const Divider(),
              const SizedBox(height: 12),
              Text(
                'Debug Tools',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  OutlinedButton.icon(
                    onPressed: _seedSampleRooms,
                    icon: const Icon(Icons.data_object),
                    label: const Text('Add Sample Rooms'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _clearLocalDatabase,
                    icon: const Icon(Icons.clear_all),
                    label: const Text('Clear Local Database'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
