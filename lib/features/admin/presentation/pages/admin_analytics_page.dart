import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/app_user.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';
import '../../../../core/utils/site_time.dart';

class AdminAnalyticsPage extends StatefulWidget {
  const AdminAnalyticsPage({super.key, this.clock});

  final DateTime Function()? clock;

  /// Builds an RFC 4180 CSV summary of analytics metrics for export.
  static String buildCsv({
    required String period,
    required int totalBookings,
    required double overallUtilizationPercent,
    required double noShowRatePercent,
    required Map<String, double> roomUtilization,
  }) {
    String escape(String value) {
      if (value.contains(',') || value.contains('"') || value.contains('\n')) {
        return '"${value.replaceAll('"', '""')}"';
      }
      return value;
    }

    final buffer = StringBuffer()
      ..writeln('section,name,value')
      ..writeln('summary,period,${escape(period)}')
      ..writeln('summary,total_bookings,$totalBookings')
      ..writeln(
        'summary,utilization_percent,${overallUtilizationPercent.toStringAsFixed(1)}',
      )
      ..writeln(
        'summary,no_show_rate_percent,${noShowRatePercent.toStringAsFixed(1)}',
      );
    for (final entry in roomUtilization.entries) {
      buffer.writeln(
        'room_utilization,${escape(entry.key)},${entry.value.toStringAsFixed(1)}',
      );
    }
    return buffer.toString();
  }

  @override
  State<AdminAnalyticsPage> createState() => _AdminAnalyticsPageState();
}

class _AdminAnalyticsPageState extends State<AdminAnalyticsPage> {
  String _selectedPeriod = '30 days';
  bool _loading = false;
  String? _error;
  Map<String, dynamic> _analyticsData = {};

  final List<String> _periods = const [
    '7 days',
    '30 days',
    '3 months',
    '6 months',
    '1 year',
  ];

  @override
  void initState() {
    super.initState();
    _loadAnalytics();
  }

  Future<void> _loadAnalytics() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final localDatabase = context.read<LocalDatabase>();
      final syncManager = context.read<DatabaseSyncManager>();
      final settings = syncManager.appSettings;

      final now = (widget.clock ?? DateTime.now)();
      final startDate = _getStartDate(now, _selectedPeriod);

      final bookings = await localDatabase.getBookings();
      final rooms = await localDatabase.getRooms();
      final users = await localDatabase.getUsers();

      final filteredBookings = bookings
          .where((b) =>
              b.startTime.isAfter(startDate) && b.startTime.isBefore(now))
          .toList();

      if (!mounted) return;
      setState(() {
        _analyticsData = _calculateAnalytics(
          filteredBookings,
          rooms,
          users,
          settings: settings,
          daysInPeriod: now.difference(startDate).inDays.clamp(1, 366),
        );
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to load analytics.');
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  DateTime _getStartDate(DateTime now, String period) {
    switch (period) {
      case '7 days':
        return now.subtract(const Duration(days: 7));
      case '30 days':
        return now.subtract(const Duration(days: 30));
      case '3 months':
        return now.subtract(const Duration(days: 90));
      case '6 months':
        return now.subtract(const Duration(days: 180));
      case '1 year':
        return now.subtract(const Duration(days: 365));
      default:
        return now.subtract(const Duration(days: 30));
    }
  }

  Map<String, dynamic> _calculateAnalytics(
    List<Booking> bookings,
    List<Room> rooms,
    List<AppUser> users, {
    required AppSettings settings,
    required int daysInPeriod,
  }) {
    final openHoursPerDay =
        (settings.businessEndHour - settings.businessStartHour).clamp(1, 24);
    final openMinutesInPeriod = daysInPeriod * openHoursPerDay * 60.0;

    final utilizedStatuses = bookings
        .where((b) =>
            b.status == BookingStatus.confirmed ||
            b.status == BookingStatus.completed)
        .toList();

    final bookingTrends = <String, int>{};
    for (final booking in bookings) {
      final siteStart = toSiteWallTime(booking.startTime, settings);
      final dateKey =
          '${siteStart.year}-${siteStart.month.toString().padLeft(2, '0')}-${siteStart.day.toString().padLeft(2, '0')}';
      bookingTrends[dateKey] = (bookingTrends[dateKey] ?? 0) + 1;
    }

    // Room utilization: booked minutes over open hours.
    final roomUtilization = <String, double>{};
    var totalBookedMinutes = 0.0;
    for (final room in rooms) {
      final roomMinutes = utilizedStatuses
          .where((b) => b.roomId == room.id)
          .fold<int>(
              0, (sum, b) => sum + b.endTime.difference(b.startTime).inMinutes);
      // The overall figure's open time covers active rooms only.
      if (room.isActive) totalBookedMinutes += roomMinutes;
      final pct = openMinutesInPeriod > 0
          ? (roomMinutes / openMinutesInPeriod * 100).clamp(0.0, 100.0)
          : 0.0;
      roomUtilization[room.name] = pct;
    }

    final activeRoomCount = rooms.where((r) => r.isActive).length;
    final totalOpenMinutes = activeRoomCount * openMinutesInPeriod;
    final overallUtilization = totalOpenMinutes > 0
        ? (totalBookedMinutes / totalOpenMinutes * 100).clamp(0.0, 100.0)
        : 0.0;

    // No-show rate among concluded/active attendance-tracked bookings.
    final noShowCount =
        bookings.where((b) => b.status == BookingStatus.noShow).length;
    final attendanceDenominator = bookings
        .where((b) =>
            b.status == BookingStatus.noShow ||
            b.status == BookingStatus.completed ||
            b.status == BookingStatus.confirmed)
        .length;
    final noShowRate = attendanceDenominator > 0
        ? (noShowCount / attendanceDenominator * 100).clamp(0.0, 100.0)
        : 0.0;

    final peakHours = List.generate(24, (_) => 0);
    for (final booking in utilizedStatuses) {
      peakHours[toSiteWallTime(booking.startTime, settings).hour]++;
    }

    final usersById = {for (final u in users) u.id: u};
    final roomsById = {for (final r in rooms) r.id: r};

    final departmentUsage = <String, int>{};
    final roomBookingCounts = <String, int>{};
    final userBookingCounts = <String, int>{};

    for (final booking in bookings) {
      final user = usersById[booking.userId];
      final dept = (user?.department != null && user!.department!.isNotEmpty)
          ? user.department!
          : 'Unknown';
      departmentUsage[dept] = (departmentUsage[dept] ?? 0) + 1;
      roomBookingCounts[booking.roomId] =
          (roomBookingCounts[booking.roomId] ?? 0) + 1;
      userBookingCounts[booking.userId] =
          (userBookingCounts[booking.userId] ?? 0) + 1;
    }

    final topRooms = roomBookingCounts.entries
        .map((e) => {
              'name': roomsById[e.key]?.name ?? e.key,
              'count': e.value,
            })
        .toList()
      ..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));

    final topUsers = userBookingCounts.entries.map((e) {
      final user = usersById[e.key];
      final name = (user?.displayName?.isNotEmpty == true)
          ? user!.displayName!
          : (user?.email ?? e.key);
      return {'name': name, 'count': e.value};
    }).toList()
      ..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));

    return {
      'bookingTrends': bookingTrends,
      'roomUtilization': roomUtilization,
      'overallUtilization': overallUtilization,
      'noShowRate': noShowRate,
      'peakHours': peakHours,
      'departmentUsage': departmentUsage,
      'topRooms': topRooms.take(5).toList(),
      'topUsers': topUsers.take(5).toList(),
      'totalBookings': bookings.length,
      'totalRooms': activeRoomCount,
      'totalUsers': users.where((u) => u.isActive).length,
    };
  }

  Future<void> _exportCsv() async {
    final csv = AdminAnalyticsPage.buildCsv(
      period: _selectedPeriod,
      totalBookings: (_analyticsData['totalBookings'] as int?) ?? 0,
      overallUtilizationPercent:
          (_analyticsData['overallUtilization'] as double?) ?? 0.0,
      noShowRatePercent: (_analyticsData['noShowRate'] as double?) ?? 0.0,
      roomUtilization:
          (_analyticsData['roomUtilization'] as Map<String, double>?) ??
              const {},
    );
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Analytics CSV copied to clipboard.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        _buildPeriodSelector(colorScheme),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.error_outline,
                                size: 48, color: colorScheme.error),
                            const SizedBox(height: 12),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              onPressed: _loadAnalytics,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildSummaryCards(colorScheme),
                          const SizedBox(height: 24),
                          _buildBookingTrendsChart(colorScheme),
                          const SizedBox(height: 24),
                          _buildRoomUtilizationChart(colorScheme),
                          const SizedBox(height: 24),
                          _buildPeakHoursHeatmap(colorScheme),
                          const SizedBox(height: 24),
                          _buildDepartmentDistributionChart(colorScheme),
                          const SizedBox(height: 24),
                          _buildTopRoomsTable(colorScheme),
                          const SizedBox(height: 24),
                          _buildTopUsersTable(colorScheme),
                        ],
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildPeriodSelector(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          const Text('Period:', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _selectedPeriod,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              items: _periods
                  .map((period) => DropdownMenuItem(
                        value: period,
                        child: Text(period),
                      ))
                  .toList(),
              onChanged: (value) {
                if (value == null) return;
                setState(() => _selectedPeriod = value);
                _loadAnalytics();
              },
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _loading ? null : _exportCsv,
            icon: const Icon(Icons.download_outlined),
            label: const Text('Export CSV'),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCards(ColorScheme colorScheme) {
    final utilization =
        ((_analyticsData['overallUtilization'] as double?) ?? 0.0)
            .toStringAsFixed(1);
    final noShowRate =
        ((_analyticsData['noShowRate'] as double?) ?? 0.0).toStringAsFixed(1);

    return LayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = constraints.maxWidth >= 560
            ? (constraints.maxWidth - 24) / 3
            : (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: itemWidth,
              child: _SummaryCard(
                title: 'Total Bookings',
                value: '${_analyticsData['totalBookings'] ?? 0}',
                icon: Icons.event_note,
                color: colorScheme.primary,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _SummaryCard(
                title: 'Utilization',
                value: '$utilization%',
                icon: Icons.pie_chart_outline,
                color: colorScheme.tertiary,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _SummaryCard(
                title: 'No-Show Rate',
                value: '$noShowRate%',
                icon: Icons.person_off_outlined,
                color: colorScheme.error,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _SummaryCard(
                title: 'Active Rooms',
                value: '${_analyticsData['totalRooms'] ?? 0}',
                icon: Icons.meeting_room,
                color: colorScheme.secondary,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _SummaryCard(
                title: 'Active Users',
                value: '${_analyticsData['totalUsers'] ?? 0}',
                icon: Icons.people,
                color: colorScheme.primary,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBookingTrendsChart(ColorScheme colorScheme) {
    final trends = _analyticsData['bookingTrends'] as Map<String, int>? ?? {};
    if (trends.isEmpty) {
      return const _EmptyChart('No booking data available');
    }

    final spots = trends.entries.map((e) {
      final date = DateTime.parse(e.key);
      return FlSpot(date.millisecondsSinceEpoch.toDouble(), e.value.toDouble());
    }).toList()
      ..sort((a, b) => a.x.compareTo(b.x));

    return _ChartCard(
      title: 'Booking Trends',
      child: LineChart(
        LineChartData(
          gridData: const FlGridData(show: true),
          titlesData: FlTitlesData(
            leftTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: true),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) {
                  final date =
                      DateTime.fromMillisecondsSinceEpoch(value.toInt());
                  return Text('${date.day}/${date.month}');
                },
              ),
            ),
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          ),
          borderData: FlBorderData(show: true),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              color: colorScheme.primary,
              barWidth: 3,
              dotData: const FlDotData(show: false),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoomUtilizationChart(ColorScheme colorScheme) {
    final utilization =
        _analyticsData['roomUtilization'] as Map<String, double>? ?? {};
    if (utilization.isEmpty) {
      return const _EmptyChart('No room utilization data available');
    }

    final sortedRooms = utilization.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return _ChartCard(
      title: 'Room Utilization (Booked Minutes / Open Hours)',
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          maxY: 100,
          titlesData: FlTitlesData(
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) => Text('${value.toInt()}%'),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) {
                  final index = value.toInt();
                  if (index < sortedRooms.length) {
                    final roomName = sortedRooms[index].key;
                    return Text(
                      roomName.length > 8
                          ? '${roomName.substring(0, 8)}...'
                          : roomName,
                      style: const TextStyle(fontSize: 10),
                    );
                  }
                  return const Text('');
                },
              ),
            ),
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          ),
          borderData: FlBorderData(show: true),
          barGroups: sortedRooms.asMap().entries.map((e) {
            return BarChartGroupData(
              x: e.key,
              barRods: [
                BarChartRodData(
                  toY: e.value.value,
                  color: colorScheme.primary,
                  width: 20,
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildPeakHoursHeatmap(ColorScheme colorScheme) {
    final peakHours = _analyticsData['peakHours'] as List<int>? ?? [];
    if (peakHours.isEmpty) {
      return const _EmptyChart('No peak hours data available');
    }

    final maxBookings = peakHours.reduce((a, b) => a > b ? a : b);
    if (maxBookings == 0) {
      return const _EmptyChart('No peak hours data available');
    }

    return _ChartCard(
      title: 'Peak Booking Hours',
      height: null,
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 6,
          mainAxisExtent: MediaQuery.textScalerOf(context).scale(44),
        ),
        itemCount: 24,
        itemBuilder: (context, index) {
          final intensity = peakHours[index] / maxBookings;
          final color = Color.lerp(
            colorScheme.surfaceContainerHighest,
            colorScheme.primary,
            intensity,
          );
          return Container(
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Center(
              child: Text(
                '$index',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: intensity > 0.5
                      ? colorScheme.onPrimary
                      : colorScheme.onSurface,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDepartmentDistributionChart(ColorScheme colorScheme) {
    final departmentUsage =
        _analyticsData['departmentUsage'] as Map<String, int>? ?? {};
    if (departmentUsage.isEmpty) {
      return const _EmptyChart('No department data available');
    }

    final total = departmentUsage.values.fold(0, (a, b) => a + b);
    final palette = [
      colorScheme.primary,
      colorScheme.secondary,
      colorScheme.tertiary,
      colorScheme.primaryContainer,
      colorScheme.error,
    ];
    final keys = departmentUsage.keys.toList();

    return _ChartCard(
      title: 'Department Usage Distribution',
      child: PieChart(
        PieChartData(
          sections: departmentUsage.entries.map((e) {
            final index = keys.indexOf(e.key);
            return PieChartSectionData(
              value: e.value.toDouble(),
              title: '${e.key}\n${(e.value / total * 100).toStringAsFixed(1)}%',
              color: palette[index % palette.length],
              radius: 80,
              titleStyle: const TextStyle(fontSize: 10),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildTopRoomsTable(ColorScheme colorScheme) {
    final topRooms =
        _analyticsData['topRooms'] as List<Map<String, dynamic>>? ?? [];
    if (topRooms.isEmpty) {
      return const _EmptyChart('No room data available');
    }

    return _ChartCard(
      title: 'Top 5 Most Booked Rooms',
      child: Column(
        children: topRooms.asMap().entries.map((entry) {
          final room = entry.value;
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: colorScheme.primaryContainer,
              child: Text(
                '${entry.key + 1}',
                style: TextStyle(color: colorScheme.onPrimaryContainer),
              ),
            ),
            title: Text(room['name'] as String),
            trailing: Text('${room['count']} bookings'),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildTopUsersTable(ColorScheme colorScheme) {
    final topUsers =
        _analyticsData['topUsers'] as List<Map<String, dynamic>>? ?? [];
    if (topUsers.isEmpty) {
      return const _EmptyChart('No user data available');
    }

    return _ChartCard(
      title: 'Top 5 Most Active Users',
      child: Column(
        children: topUsers.asMap().entries.map((entry) {
          final user = entry.value;
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: colorScheme.secondaryContainer,
              child: Text(
                '${entry.key + 1}',
                style: TextStyle(color: colorScheme.onSecondaryContainer),
              ),
            ),
            title: Text(user['name'] as String),
            trailing: Text('${user['count']} bookings'),
          );
        }).toList(),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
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
          children: [
            Icon(icon, size: 28, color: color),
            const SizedBox(height: 8),
            Text(
              value,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.title,
    required this.child,
    this.height = 200,
  });

  final String title;
  final Widget child;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            if (height != null)
              SizedBox(height: height, child: child)
            else
              child,
          ],
        ),
      ),
    );
  }
}

class _EmptyChart extends StatelessWidget {
  const _EmptyChart(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.bar_chart,
                  size: 48, color: colorScheme.onSurfaceVariant),
              const SizedBox(height: 16),
              Text(
                message,
                style: TextStyle(color: colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
