import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/app_error.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../auth/presentation/viewmodels/auth_view_model.dart';
import '../../../maps/services/open_directions.dart';
import '../widgets/day_schedule.dart';

/// Room detail page (`/rooms/:roomId`) with facts, amenities, directions, and [DaySchedule].
class RoomDetailPage extends StatefulWidget {
  const RoomDetailPage({
    super.key,
    required this.roomId,
    this.clock,
    this.embedded = false,
    this.isOffline = false,
    this.onEditRoom,
    this.onDeleteRoom,
  });

  final String roomId;
  final DateTime Function()? clock;
  final bool embedded;
  final bool isOffline;
  final VoidCallback? onEditRoom;
  final VoidCallback? onDeleteRoom;

  @override
  State<RoomDetailPage> createState() => _RoomDetailPageState();
}

class _RoomDetailPageState extends State<RoomDetailPage> {
  Room? _room;
  List<Booking> _bookings = const [];
  AppSettings _settings = AppSettings.defaults();
  bool _loading = true;
  String? _error;

  late DateTime _selectedDay;
  final Map<String, List<Booking>> _remoteDayBookings = {};
  bool _loadingRemoteDay = false;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final n = _now;
    _selectedDay = DateTime(n.year, n.month, n.day);
    Future.microtask(_load);
  }

  @override
  void didUpdateWidget(covariant RoomDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roomId != widget.roomId) {
      _remoteDayBookings.clear();
      _load();
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = context.read<LocalDatabase>();
      final room = await db.getRoomById(widget.roomId);
      final bookings = room != null
          ? await db.getBookings(roomId: widget.roomId)
          : const <Booking>[];
      final settings = AppSettings.defaults();
      if (!mounted) return;
      setState(() {
        _room = room;
        _bookings = bookings;
        _settings = settings;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load room details.';
        _loading = false;
      });
    }
  }

  String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  bool _isDayInSyncedWindow(DateTime day) {
    final n = _now;
    final today = DateTime(n.year, n.month, n.day);
    return day.difference(today).inDays <= 7;
  }

  Future<void> _onSelectDay(DateTime day) async {
    setState(() => _selectedDay = day);
    if (_isDayInSyncedWindow(day)) return;

    final key = _dayKey(day);
    if (_remoteDayBookings.containsKey(key)) return;

    final syncManager = context.read<DatabaseSyncManager>();

    setState(() => _loadingRemoteDay = true);
    try {
      final dayStart = DateTime(day.year, day.month, day.day);
      final dayEnd = dayStart.add(const Duration(days: 1));
      final fetched = await syncManager.remoteApi.fetchBookings(
        from: dayStart,
        to: dayEnd,
      );
      if (!mounted) return;
      setState(() {
        _remoteDayBookings[key] =
            fetched.where((b) => b.roomId == widget.roomId).toList();
        _loadingRemoteDay = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingRemoteDay = false);
    }
  }

  void _bookSlot(DateTime day, DateTime start) {
    final dayStr = _dayKey(day);
    final startStr =
        '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}';
    context.push(Uri(
      path: '/bookings/new',
      queryParameters: {
        'roomId': widget.roomId,
        'day': dayStr,
        'start': startStr,
      },
    ).toString());
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = context.watch<AuthViewModel>().isAdmin;
    final currentUserId = context.watch<AuthViewModel>().user?.uid;
    final isOnline = !widget.isOffline;

    Widget body;
    if (_loading) {
      body = const AppLoading(message: 'Loading room...');
    } else if (_error != null) {
      body = AppError(message: _error!, onRetry: _load);
    } else if (_room == null) {
      body = EmptyState(
        icon: Icons.meeting_room_outlined,
        title: 'This room is no longer available.',
        body: 'It may have been removed or renamed.',
        action: widget.embedded
            ? null
            : OutlinedButton(
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/rooms');
                  }
                },
                child: const Text('Back to rooms'),
              ),
      );
    } else {
      final room = _room!;
      final hasImage =
          room.imageUrl != null && room.imageUrl!.trim().isNotEmpty;
      final hasCoords = room.latitude != null && room.longitude != null;
      final dayKey = _dayKey(_selectedDay);
      final inWindow = _isDayInSyncedWindow(_selectedDay);
      final isDaySynced = inWindow || _remoteDayBookings.containsKey(dayKey);
      final dayBookings =
          inWindow ? _bookings : (_remoteDayBookings[dayKey] ?? const []);

      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            if (hasImage) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.network(
                  room.imageUrl!,
                  height: 180,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            Semantics(
              header: true,
              child: Text(
                room.name,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${formatPeople(room.capacity)} · ${room.location}',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            if (room.description != null &&
                room.description!.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(room.description!),
            ],
            if (room.amenityIds.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final amenity in room.amenityIds)
                    Chip(
                      label: Text(amenity),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            if (hasCoords) ...[
              const SizedBox(height: AppSpacing.md),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => openDirections(context, room),
                  icon: const Icon(Icons.directions),
                  label: const Text('Directions'),
                ),
              ),
            ],
            if (isAdmin &&
                (widget.onEditRoom != null || widget.onDeleteRoom != null)) ...[
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                children: [
                  if (widget.onEditRoom != null)
                    OutlinedButton.icon(
                      onPressed: widget.onEditRoom,
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit room'),
                    ),
                  if (widget.onDeleteRoom != null)
                    OutlinedButton.icon(
                      onPressed: widget.onDeleteRoom,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete room'),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Semantics(
              header: true,
              child: Text(
                'Schedule',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            DaySchedule(
              selectedDay: _selectedDay,
              onSelectDay: _onSelectDay,
              bookings: dayBookings,
              settings: _settings,
              now: _now,
              currentUserId: currentUserId,
              onBookSlot: _bookSlot,
              isDaySynced: isDaySynced,
              isOffline: !isOnline,
              loadingDay: _loadingRemoteDay,
            ),
          ],
        ),
      );
    }

    if (widget.embedded) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_room?.name ?? 'Room'),
      ),
      body: body,
    );
  }
}
