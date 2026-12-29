import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart' as db;
import '../../../../core/database/sync_refresh_mixin.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/site_time.dart';
import '../../../../shared/widgets/app_error.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../auth/presentation/viewmodels/auth_view_model.dart';
import '../viewmodels/booking_view_model.dart';
import '../widgets/cancel_booking.dart';
import '../widgets/check_in_control.dart';
import 'edit_booking_page.dart';

class BookingListPage extends StatelessWidget {
  const BookingListPage({
    super.key,
    this.filter,
    this.clock = DateTime.now,
  });

  /// `history` opens the History tab; anything else opens Upcoming.
  final String? filter;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<BookingViewModel>(
      create: (context) => BookingViewModel(
        syncManager: context.read<DatabaseSyncManager>(),
        localDatabase: context.read<LocalDatabase>(),
        currentUserId: () => context.read<AuthViewModel>().user?.uid,
      )..load(),
      child: DefaultTabController(
        length: 2,
        initialIndex: filter == 'history' ? 1 : 0,
        child: _BookingListView(clock: clock),
      ),
    );
  }
}

/// A booking that is still open and has not ended.
bool isUpcoming(db.Booking booking, DateTime now) =>
    booking.endTime.isAfter(now) &&
    (booking.status == db.BookingStatus.pending ||
        booking.status == db.BookingStatus.confirmed);

/// Formats a day heading ("Today", "Tomorrow", or e.g. "Thu, 18 Jun")
/// in site time.
String formatSiteDayHeading(
  DateTime siteDay,
  DateTime siteNow,
) {
  final today = DateTime.utc(siteNow.year, siteNow.month, siteNow.day);
  final target = DateTime.utc(siteDay.year, siteDay.month, siteDay.day);
  final diff = target.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  return formatDay(target, now: today);
}

/// Groups [bookings] by site day, preserving their order within each day.
List<({String heading, List<db.Booking> items})> groupBookingsBySiteDay(
  List<db.Booking> bookings,
  AppSettings settings,
  DateTime now,
) {
  final siteNow = toSiteWallTime(now, settings);
  final groups = <DateTime, List<db.Booking>>{};
  for (final b in bookings) {
    final siteStart = toSiteWallTime(b.startTime, settings);
    final key = DateTime.utc(siteStart.year, siteStart.month, siteStart.day);
    groups.putIfAbsent(key, () => []).add(b);
  }
  return [
    for (final entry in groups.entries)
      (
        heading: formatSiteDayHeading(entry.key, siteNow),
        items: entry.value,
      ),
  ];
}

/// Returns a plain-English status label only when the booking is not simply
/// confirmed and synced.
String? bookingRowStatusLabel(db.Booking booking) {
  if (booking.syncStatus == db.SyncStatus.failed) {
    return 'Not sent';
  }
  if (booking.syncStatus == db.SyncStatus.pendingUp) {
    return 'Waiting to be sent';
  }
  return switch (booking.status) {
    db.BookingStatus.confirmed || db.BookingStatus.completed => null,
    db.BookingStatus.pending => 'Waiting for approval',
    db.BookingStatus.cancelled => 'Cancelled',
    db.BookingStatus.rejected => 'Rejected',
    db.BookingStatus.noShow => 'Missed',
  };
}

class _BookingListView extends StatefulWidget {
  const _BookingListView({required this.clock});

  final DateTime Function() clock;

  @override
  State<_BookingListView> createState() => _BookingListViewState();
}

class _BookingListViewState extends State<_BookingListView>
    with SyncRefreshMixin<_BookingListView> {
  Map<String, String> _roomNames = const {};
  int _historyLimit = 50;

  @override
  Future<void> onSyncCompleted() async {
    if (!mounted) return;
    await Future.wait([
      context.read<BookingViewModel>().load(silent: true),
      _loadRoomNames(),
    ]);
  }

  @override
  void initState() {
    super.initState();
    _loadRoomNames();
  }

  Future<void> _loadRoomNames() async {
    try {
      final rooms = await context.read<LocalDatabase>().getRooms();
      if (mounted) {
        setState(() {
          _roomNames = {for (final room in rooms) room.id: room.name};
        });
      }
    } catch (_) {
      // Rows fall back to "Unknown room".
    }
  }

  Future<void> _refresh(BookingViewModel vm) async {
    await pullToRefresh();
  }

  Future<void> _goNew(BuildContext context, BookingViewModel vm) async {
    await context.push('/bookings/new', extra: vm);
    if (mounted) await _refresh(vm);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<BookingViewModel>();
    final uid = context.watch<AuthViewModel>().user?.uid;
    final settings = context.read<DatabaseSyncManager?>()?.appSettings ??
        AppSettings.defaults();
    final error = vm.error;
    // Only the signed-in user's bookings; the router keeps others signed in.
    final mine = [
      for (final booking in vm.bookings)
        if (uid == null || booking.userId == uid) booking,
    ];

    if (error != null && vm.bookings.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(error)));
        vm.clearError();
      });
    }

    final Widget body;
    if (vm.loading) {
      body = const AppLoading(message: 'Loading bookings...');
    } else if (error != null && vm.bookings.isEmpty) {
      body = AppError(message: error, onRetry: () => _refresh(vm));
    } else if (mine.isEmpty) {
      body = RefreshIndicator(
        onRefresh: () => _refresh(vm),
        child: LayoutBuilder(
          builder: (context, constraints) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              SizedBox(
                height: constraints.maxHeight,
                child: EmptyState(
                  icon: Icons.event_note_outlined,
                  title: 'No bookings yet.',
                  body: 'Book a room and it will show up here.',
                  action: ElevatedButton.icon(
                    onPressed: () => _goNew(context, vm),
                    icon: const Icon(Icons.add),
                    label: const Text('New booking'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      final now = widget.clock();
      final upcoming = mine.where((b) => isUpcoming(b, now)).toList();
      final historyAll = mine.where((b) => !isUpcoming(b, now)).toList()
        ..sort((a, b) => b.startTime.compareTo(a.startTime));
      final hasMoreHistory = historyAll.length > _historyLimit;
      final history = historyAll.take(_historyLimit).toList();

      body = TabBarView(
        children: [
          _tab(
            vm,
            upcoming,
            'No upcoming bookings',
            settings,
            now,
          ),
          _tab(
            vm,
            history,
            'No past bookings',
            settings,
            now,
            hasMore: hasMoreHistory,
            onShowMore: () => setState(() => _historyLimit += 50),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('My bookings'),
        bottom: const TabBar(
          tabs: [Tab(text: 'Upcoming'), Tab(text: 'History')],
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: body,
        ),
      ),
      floatingActionButton: vm.loading || mine.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _goNew(context, vm),
              icon: const Icon(Icons.add),
              label: const Text('New booking'),
            ),
    );
  }

  Widget _tab(
    BookingViewModel vm,
    List<db.Booking> bookings,
    String emptyTitle,
    AppSettings settings,
    DateTime now, {
    bool hasMore = false,
    VoidCallback? onShowMore,
  }) {
    if (bookings.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _refresh(vm),
        child: LayoutBuilder(
          builder: (context, constraints) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              SizedBox(
                height: constraints.maxHeight,
                child: EmptyState(
                  icon: Icons.event_available,
                  title: emptyTitle,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final groups = groupBookingsBySiteDay(bookings, settings, now);
    final entries = <Widget>[];
    for (final group in groups) {
      entries.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(
            0,
            AppSpacing.md,
            0,
            AppSpacing.xs,
          ),
          child: Text(
            group.heading,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
      );
      for (final b in group.items) {
        entries.add(
          _BookingRow(
            booking: b,
            roomName: _roomNames[b.roomId] ?? 'Unknown room',
            settings: settings,
            clock: widget.clock,
          ),
        );
      }
    }
    if (hasMore && onShowMore != null) {
      entries.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Center(
            child: OutlinedButton(
              onPressed: onShowMore,
              child: const Text('Show more'),
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _refresh(vm),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          96,
        ),
        children: entries,
      ),
    );
  }
}

class _BookingRow extends StatelessWidget {
  const _BookingRow({
    required this.booking,
    required this.roomName,
    required this.settings,
    required this.clock,
  });

  final db.Booking booking;
  final String roomName;
  final AppSettings settings;
  final DateTime Function() clock;

  Future<void> _openEdit(BuildContext context) async {
    final vm = context.read<BookingViewModel>();
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider<BookingViewModel>.value(
          value: vm,
          child: EditBookingPage(booking: booking, clock: clock),
        ),
      ),
    );
    await vm.refresh();
  }

  void _openDetailSheet(BuildContext context) {
    final siteStart = toSiteWallTime(booking.startTime, settings);
    final siteEnd = toSiteWallTime(booking.endTime, settings);
    final statusLabel = bookingRowStatusLabel(booking);
    final upcoming = isUpcoming(booking, clock());

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final muted = theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  (booking.title?.trim().isNotEmpty == true)
                      ? booking.title!
                      : roomName,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(roomName, style: muted),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '${formatDay(siteStart, now: toSiteWallTime(clock(), settings))}, '
                  '${formatRange(sheetContext, siteStart, siteEnd)}',
                  style: theme.textTheme.bodyLarge,
                ),
                if (statusLabel != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(statusLabel, style: muted),
                ],
                if (booking.notes?.trim().isNotEmpty == true) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(booking.notes!, style: theme.textTheme.bodyMedium),
                ],
                if (upcoming) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            _openEdit(context);
                          },
                          child: const Text('Change'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                          ),
                          onPressed: () async {
                            Navigator.of(sheetContext).pop();
                            await confirmAndCancelBooking(
                              context,
                              booking,
                              roomName: roomName,
                            );
                          },
                          child: const Text('Cancel booking'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final siteStart = toSiteWallTime(booking.startTime, settings);
    final siteEnd = toSiteWallTime(booking.endTime, settings);
    final hasTitle = booking.title?.trim().isNotEmpty == true;
    final primaryText = hasTitle ? booking.title! : roomName;
    final statusLabel = bookingRowStatusLabel(booking);
    final syncFailed = booking.syncStatus == db.SyncStatus.failed;

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openDetailSheet(context),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formatRange(context, siteStart, siteEnd),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          primaryText,
                          style: theme.textTheme.bodyLarge,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (hasTitle)
                          Text(
                            roomName,
                            style: muted,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (statusLabel != null)
                          if (booking.syncStatus == db.SyncStatus.pendingUp)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.sync,
                                  size: 14,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    statusLabel,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          else
                            Text(
                              statusLabel,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: syncFailed
                                    ? theme.colorScheme.error
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
              if (syncFailed) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Could not be sent.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
                Row(
                  children: [
                    TextButton(
                      onPressed: () =>
                          context.read<BookingViewModel>().refresh(),
                      child: const Text('Try again'),
                    ),
                    TextButton(
                      onPressed: () => context
                          .read<BookingViewModel>()
                          .cancelBooking(booking.id),
                      child: const Text('Remove'),
                    ),
                  ],
                ),
              ],
              if (isUpcoming(booking, clock())) ...[
                const SizedBox(height: AppSpacing.xs),
                CheckInControl(booking: booking, clock: clock),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
