import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/booking.dart' as db;
import '../../../../core/database/sync_refresh_mixin.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/app_error.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../../shared/widgets/status_badge.dart';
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

class _BookingListView extends StatefulWidget {
  const _BookingListView({required this.clock});

  final DateTime Function() clock;

  @override
  State<_BookingListView> createState() => _BookingListViewState();
}

class _BookingListViewState extends State<_BookingListView>
    with SyncRefreshMixin<_BookingListView> {
  Map<String, String> _roomNames = const {};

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
      body = TabBarView(
        children: [
          _tab(vm, mine.where((b) => isUpcoming(b, now)).toList(),
              'No upcoming bookings'),
          _tab(vm, mine.where((b) => !isUpcoming(b, now)).toList(),
              'No past bookings'),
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
      body: body,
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
  ) {
    return RefreshIndicator(
      onRefresh: () => _refresh(vm),
      child: bookings.isEmpty
          ? LayoutBuilder(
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
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              // Room below the last row for the floating button.
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                96,
              ),
              itemCount: bookings.length,
              itemBuilder: (context, index) => _BookingCard(
                booking: bookings[index],
                roomName: _roomNames[bookings[index].roomId] ?? 'Unknown room',
                onChanged: _loadRoomNames,
                clock: widget.clock,
              ),
            ),
    );
  }
}

class _BookingCard extends StatelessWidget {
  const _BookingCard({
    required this.booking,
    required this.roomName,
    required this.onChanged,
    required this.clock,
  });

  final db.Booking booking;
  final String roomName;
  final Future<void> Function() onChanged;
  final DateTime Function() clock;

  Future<void> _open(BuildContext context) async {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final notes = booking.notes;

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(context),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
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
                          formatRange(
                              context, booking.startTime, booking.endTime),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          '${formatDay(booking.startTime)} · '
                          '${formatDuration(booking.endTime.difference(booking.startTime))}',
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                  if (isUpcoming(booking, clock()))
                    PopupMenuButton<String>(
                      tooltip: 'Booking actions',
                      onSelected: (value) {
                        if (value == 'edit') {
                          _open(context);
                        } else {
                          confirmAndCancelBooking(context, booking);
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(
                          value: 'cancel',
                          child: Text('Cancel booking'),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                (booking.title?.trim().isNotEmpty == true)
                    ? booking.title!
                    : 'Booked',
                style: theme.textTheme.titleMedium,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                roomName,
                style: muted,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (notes != null && notes.isNotEmpty)
                Text(
                  notes,
                  style: muted,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              const SizedBox(height: AppSpacing.sm),
              StatusBadge.booking(booking),
              if (isUpcoming(booking, clock())) ...[
                const SizedBox(height: AppSpacing.sm),
                CheckInControl(booking: booking, clock: clock),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
