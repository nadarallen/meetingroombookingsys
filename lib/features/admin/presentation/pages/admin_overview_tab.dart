import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';
import '../../../../core/database/sync_refresh_mixin.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/site_time.dart';
import '../../../../shared/widgets/day_bar.dart';
import '../../../../shared/widgets/day_bar_geometry.dart';

class AdminOverviewTab extends StatefulWidget {
  const AdminOverviewTab({
    super.key,
    required this.onViewAnalytics,
    required this.onSendBroadcast,
    this.clock,
  });

  final VoidCallback onViewAnalytics;
  final VoidCallback onSendBroadcast;
  final DateTime Function()? clock;

  @override
  State<AdminOverviewTab> createState() => _AdminOverviewTabState();
}

class _AdminOverviewTabState extends State<AdminOverviewTab>
    with SyncRefreshMixin<AdminOverviewTab> {
  late Future<_OverviewData> _dataFuture;
  bool _initialized = false;

  @override
  Future<void> onSyncCompleted() async {
    if (!mounted) return;
    _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _dataFuture = _loadData();
    }
  }

  void _reload() {
    setState(() {
      _dataFuture = _loadData();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final settings =
        context.read<DatabaseSyncManager?>()?.appSettingsListenable;
    if (settings == null) {
      return _buildBody(colorScheme, AppSettings.defaults());
    }
    return ValueListenableBuilder<AppSettings>(
      valueListenable: settings,
      builder: (context, value, _) => _buildBody(colorScheme, value),
    );
  }

  Widget _buildBody(ColorScheme colorScheme, AppSettings appSettings) {
    final isApprovalMode =
        appSettings.confirmationMode == ConfirmationMode.approval;
    return FutureBuilder<_OverviewData>(
      future: _dataFuture,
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
                    'Unable to load overview.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _reload,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        }

        final data = snapshot.data!;
        final now = (widget.clock ?? DateTime.now)();

        return RefreshIndicator(
          onRefresh: pullToRefresh,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isApprovalMode) ...[
                  Text(
                    'Waiting for approval',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  if (data.pendingApprovals.isEmpty)
                    Text(
                      'No bookings waiting for approval.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    )
                  else
                    ...data.pendingApprovals.map(
                      (booking) => _PendingApprovalRow(
                        booking: booking,
                        roomName: data.roomNames[booking.roomId] ?? 'Room',
                        onApprove: () => _handleApproval(booking, true),
                        onReject: () => _handleApproval(booking, false),
                      ),
                    ),
                  const SizedBox(height: 24),
                ],
                Text(
                  'Today by room',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (data.rooms.isEmpty)
                  Text(
                    'No rooms available.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  )
                else
                  ...data.rooms.map((room) {
                    final roomBookings = data.todayBookingsList
                        .where((b) =>
                            b.roomId == room.id &&
                            b.status != BookingStatus.cancelled &&
                            b.status != BookingStatus.rejected)
                        .toList();
                    final ranges = roomBookings
                        .map(
                          (b) => DayBarRange(
                            start: b.startTime,
                            end: b.endTime,
                          ),
                        )
                        .toList();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  room.name,
                                  style: Theme.of(context).textTheme.titleSmall,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                '${roomBookings.length} today',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          DayBar(
                            dayStart: startOfSiteDay(
                              now,
                              appSettings,
                              hour: appSettings.businessStartHour,
                            ),
                            dayEnd: startOfSiteDay(
                              now,
                              appSettings,
                              hour: appSettings.businessEndHour,
                            ),
                            now: now,
                            bookedRanges: ranges,
                            settings: appSettings,
                          ),
                        ],
                      ),
                    );
                  }),
                const SizedBox(height: 24),
                Text(
                  'Summary',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Table(
                  border: TableBorder(
                    horizontalInside: BorderSide(
                      color: colorScheme.outlineVariant,
                    ),
                  ),
                  columnWidths: const {
                    0: FlexColumnWidth(2),
                    1: FlexColumnWidth(1),
                  },
                  children: [
                    _summaryRow(context, 'Today', '${data.todayCount}'),
                    _summaryRow(context, 'This week', '${data.weekCount}'),
                    _summaryRow(context, 'This month', '${data.monthCount}'),
                    _summaryRow(
                      context,
                      'Use of rooms',
                      '${data.roomUtilization}%',
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.onViewAnalytics,
                      icon: const Icon(Icons.analytics_outlined),
                      label: const Text('Analytics'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.onSendBroadcast,
                      icon: const Icon(Icons.campaign_outlined),
                      label: const Text('Broadcast'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  TableRow _summaryRow(BuildContext context, String label, String value) {
    return TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            value,
            style: Theme.of(context).textTheme.titleSmall,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }

  Future<void> _handleApproval(Booking booking, bool approve) async {
    final syncManager = context.read<DatabaseSyncManager?>();
    final localDb = context.read<LocalDatabase>();
    try {
      if (syncManager != null) {
        await syncManager.updateBookingStatus(
          booking.id,
          approve ? BookingStatus.confirmed : BookingStatus.rejected,
        );
      } else {
        await localDb.upsertBooking(
          booking.copyWith(
            status: approve ? BookingStatus.confirmed : BookingStatus.rejected,
            updatedAt: DateTime.now(),
          ),
        );
      }
      if (!mounted) return;
      _reload();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update booking.')),
      );
    }
  }

  Future<_OverviewData> _loadData() async {
    final localDb = context.read<LocalDatabase>();
    final settings = context.read<DatabaseSyncManager>().appSettings;
    final now = (widget.clock ?? DateTime.now)();
    final wallNow = toSiteWallTime(now, settings);
    final startOfDay = startOfSiteDay(now, settings);
    final endOfDay = startOfDay.add(const Duration(days: 1));
    final startOfWeek =
        startOfDay.subtract(Duration(days: wallNow.weekday - 1));
    final startOfMonth = fromSiteWallTime(
      DateTime.utc(wallNow.year, wallNow.month, 1),
      settings,
    );

    final allBookings = await localDb.getBookings();
    final allRooms = await localDb.getRooms();

    final todayList = allBookings
        .where(
          (b) =>
              !b.startTime.isBefore(startOfDay) &&
              b.startTime.isBefore(endOfDay),
        )
        .toList();

    final weekCount =
        allBookings.where((b) => !b.startTime.isBefore(startOfWeek)).length;
    final monthCount =
        allBookings.where((b) => !b.startTime.isBefore(startOfMonth)).length;
    final pendingApprovals = allBookings
        .where((b) => b.status == BookingStatus.pending)
        .toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));

    final activeToday =
        todayList.where((b) => b.status != BookingStatus.cancelled).toList();
    final totalHoursBooked = activeToday.fold<double>(
      0,
      (sum, b) => sum + b.endTime.difference(b.startTime).inMinutes / 60.0,
    );
    final hoursPerDay = (settings.businessEndHour - settings.businessStartHour)
        .clamp(0, 24)
        .toDouble();
    final availableHours = allRooms.length * hoursPerDay;
    final utilization = availableHours > 0
        ? (totalHoursBooked / availableHours * 100).round().clamp(0, 100)
        : 0;

    return _OverviewData(
      rooms: allRooms,
      roomNames: {for (final r in allRooms) r.id: r.name},
      todayBookingsList: todayList,
      pendingApprovals: pendingApprovals,
      todayCount: todayList.length,
      weekCount: weekCount,
      monthCount: monthCount,
      roomUtilization: utilization,
    );
  }
}

class _PendingApprovalRow extends StatelessWidget {
  const _PendingApprovalRow({
    required this.booking,
    required this.roomName,
    required this.onApprove,
    required this.onReject,
  });

  final Booking booking;
  final String roomName;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (booking.title ?? '').trim().isNotEmpty
                      ? booking.title!
                      : 'Booked',
                  style: Theme.of(context).textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '$roomName · ${formatDay(booking.startTime, settings: context.read<DatabaseSyncManager>().appSettings)} · ${formatRange(context, booking.startTime, booking.endTime, settings: context.read<DatabaseSyncManager>().appSettings)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onReject,
            child: const Text('Reject'),
          ),
          const SizedBox(width: 4),
          FilledButton(
            onPressed: onApprove,
            child: const Text('Approve'),
          ),
        ],
      ),
    );
  }
}

class _OverviewData {
  const _OverviewData({
    required this.rooms,
    required this.roomNames,
    required this.todayBookingsList,
    required this.pendingApprovals,
    required this.todayCount,
    required this.weekCount,
    required this.monthCount,
    required this.roomUtilization,
  });

  final List<Room> rooms;
  final Map<String, String> roomNames;
  final List<Booking> todayBookingsList;
  final List<Booking> pendingApprovals;
  final int todayCount;
  final int weekCount;
  final int monthCount;
  final int roomUtilization;
}
