import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';
import '../../../../core/database/sync_coordinator.dart';
import '../../../../core/database/sync_refresh_mixin.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/theme/theme_notifier.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/room_availability.dart';
import '../../../../core/utils/site_time.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/day_bar.dart';
import '../../../../shared/widgets/day_bar_geometry.dart';
import '../../../../shared/widgets/time_format.dart';
import '../../../auth/presentation/viewmodels/auth_view_model.dart';
import '../../../auth/presentation/widgets/sign_out_helper.dart';
import '../../../bookings/presentation/widgets/check_in_control.dart';

enum _HomeMenu { profile, appearance, logout }

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.clock = DateTime.now});

  final DateTime Function() clock;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SyncRefreshMixin<HomePage> {
  Timer? _minuteTimer;
  DatabaseSyncManager? _syncManager;
  AppSettings _settings = AppSettings.defaults();
  List<Room> _rooms = const [];
  List<Booking> _bookings = const [];
  Map<String, String> _recommendedReasons = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _syncManager = context.read<DatabaseSyncManager?>();
    _settings = _syncManager?.appSettings ?? AppSettings.defaults();
    _syncManager?.appSettingsListenable.addListener(_onSettingsChanged);
    _minuteTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) {
        if (mounted) {
          setState(() {});
        }
      },
    );
    unawaited(_loadFromLocalDb());
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final next = _syncManager?.appSettings;
    if (next != null && next != _settings) {
      setState(() => _settings = next);
    }
  }

  @override
  Future<void> onSyncCompleted() => _loadFromLocalDb(silent: true);

  @override
  void dispose() {
    _syncManager?.appSettingsListenable.removeListener(_onSettingsChanged);
    _minuteTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadFromLocalDb({bool silent = false}) async {
    final db = context.read<LocalDatabase?>();
    final uid = context.read<AuthViewModel?>()?.user?.uid;
    if (db == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    try {
      final rooms = await db.getRooms();
      final bookings = await db.getBookings();
      final reasons = <String, String>{};
      if (uid != null) {
        final counts = <String, int>{};
        for (final b in bookings) {
          if (b.userId == uid &&
              b.status != BookingStatus.cancelled &&
              b.status != BookingStatus.rejected) {
            counts[b.roomId] = (counts[b.roomId] ?? 0) + 1;
          }
        }
        for (final entry in counts.entries) {
          if (entry.value >= 3) {
            reasons[entry.key] = 'You book this room often';
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _rooms = rooms.where((r) => r.isActive).toList();
        _bookings = bookings;
        _recommendedReasons = reasons;
        _loading = false;
      });
    } catch (_) {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  String _bookingSubtitle(Booking booking) {
    final room = _rooms.where((r) => r.id == booking.roomId).firstOrNull;
    final roomName = room?.name ?? '';
    final title = booking.title ?? 'Booking';
    return roomName.isNotEmpty ? '$roomName · $title' : title;
  }

  String _firstName(String fullName) {
    final parts = fullName.trim().split(RegExp(r'\s+'));
    return parts.isEmpty || parts.first.isEmpty ? 'there' : parts.first;
  }

  String _initials(String fullName) {
    final parts =
        fullName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final user = auth.user;
    final settings = _settings;
    final now = widget.clock();

    final greeting = user != null
        ? 'Hello, ${_firstName(user.fullName)}'
        : AppStrings.appName;

    return Scaffold(
      appBar: AppBar(
        title: Semantics(
          label: user != null ? 'Hello, ${user.fullName}' : AppStrings.appName,
          child: ExcludeSemantics(child: Text(greeting)),
        ),
        actions: [
          PopupMenuButton<_HomeMenu>(
            tooltip: 'Account menu',
            onSelected: (value) => _handleMenu(context, value),
            icon: CircleAvatar(
              radius: 16,
              child: Text(
                user != null ? _initials(user.fullName) : '?',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _HomeMenu.profile,
                child: Text('Profile'),
              ),
              PopupMenuItem(
                value: _HomeMenu.appearance,
                child: Text('Appearance'),
              ),
              PopupMenuItem(
                value: _HomeMenu.logout,
                child: Text('Sign out'),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: MediaQuery.textScalerOf(context).scale(1.0) > 1.3
          ? FloatingActionButton(
              onPressed: () => context.go('/bookings/new'),
              tooltip: 'New booking',
              child: const Icon(Icons.add, semanticLabel: 'New booking'),
            )
          : FloatingActionButton.extended(
              onPressed: () => context.go('/bookings/new'),
              icon: const Icon(Icons.add),
              label: const Text('New booking'),
            ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 840;
          final nextBooking = _findNextBooking(user?.uid, now);
          final nextBookingSection = _buildNextBookingSection(
            context,
            nextBooking,
            now,
          );
          final freeNowSection = _buildFreeNowSection(
            context,
            settings,
            user?.uid,
            now,
          );

          final shortcuts = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.meeting_room_outlined),
                title: const Text('See all rooms'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/rooms'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.map_outlined),
                title: const Text('Map'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/rooms/map'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.chat_bubble_outline),
                title: const Text('Assistant'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/chat'),
              ),
            ],
          );

          return RefreshIndicator(
            onRefresh: pullToRefresh,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                96 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1040),
                    child: isWide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    nextBookingSection,
                                    const SizedBox(height: AppSpacing.xl),
                                    shortcuts,
                                  ],
                                ),
                              ),
                              const SizedBox(width: 48),
                              Expanded(child: freeNowSection),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              nextBookingSection,
                              const SizedBox(height: AppSpacing.xl),
                              freeNowSection,
                              const SizedBox(height: AppSpacing.xl),
                              shortcuts,
                            ],
                          ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Booking? _findNextBooking(String? uid, DateTime now) {
    if (uid == null) return null;
    final horizon = now.add(const Duration(hours: 24));
    final candidates = _bookings.where((b) {
      if (b.userId != uid) return false;
      if (b.status != BookingStatus.pending &&
          b.status != BookingStatus.confirmed) {
        return false;
      }
      final isRunning = !b.startTime.isAfter(now) && b.endTime.isAfter(now);
      final isUpcoming =
          b.startTime.isAfter(now) && !b.startTime.isAfter(horizon);
      return isRunning || isUpcoming;
    }).toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));

    return candidates.isEmpty ? null : candidates.first;
  }

  Widget _buildNextBookingSection(
    BuildContext context,
    Booking? booking,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('Next booking', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (_loading)
          const AppLoading()
        else if (booking == null)
          Text(
            'Nothing planned in the next 24 hours.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          InkWell(
            onTap: () => context.go('/bookings'),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          formatRange(
                            context,
                            booking.startTime,
                            booking.endTime,
                            settings: _settings,
                          ),
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        !booking.startTime.isAfter(now)
                            ? 'Now'
                            : 'in ${formatDuration(booking.startTime.difference(now))}',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _bookingSubtitle(booking),
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  CheckInControl(booking: booking, clock: widget.clock),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFreeNowSection(
    BuildContext context,
    AppSettings settings,
    String? uid,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    const minSlot = Duration(minutes: 30);

    final dayStart = startOfSiteDay(
      now,
      settings,
      hour: settings.businessStartHour,
    );
    final dayEnd = startOfSiteDay(
      now,
      settings,
      hour: settings.businessEndHour,
    );
    final isOutsideHours = !dayEnd.isAfter(dayStart) ||
        now.isBefore(dayStart) ||
        !now.isBefore(dayEnd);

    final roomEntries = _rooms.map((room) {
      final roomBookings = _bookings.where((b) => b.roomId == room.id).toList();
      final availability = evaluateRoomAvailability(
        bookings: roomBookings,
        settings: settings,
        now: now,
        minFreeDuration: minSlot,
      );
      return (
        room: room,
        bookings: roomBookings,
        availability: availability,
        reason: _recommendedReasons[room.id],
      );
    }).toList();

    final freeRooms = roomEntries
        .where((e) => e.availability.isFreeForAtLeast(minSlot))
        .toList()
      ..sort((a, b) {
        final aRec = a.reason != null ? 0 : 1;
        final bRec = b.reason != null ? 0 : 1;
        if (aRec != bRec) return aRec.compareTo(bRec);
        return b.availability.freeDuration
            .compareTo(a.availability.freeDuration);
      });

    final topFree = freeRooms.take(4).toList();

    final coordinator = context.watch<SyncCoordinator?>();
    final waitingForInitialSync = _rooms.isEmpty &&
        coordinator != null &&
        coordinator.isSyncing &&
        coordinator.lastSuccessAt == null;

    Widget content;
    if (_loading || waitingForInitialSync) {
      content = const AppLoading();
    } else if (_rooms.isEmpty) {
      content = Text(
        'No rooms available.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    } else if (isOutsideHours) {
      final nextOpen = now.isBefore(dayStart)
          ? dayStart
          : dayStart.add(const Duration(days: 1));
      content = Text(
        'Closed. Opens at ${formatTime(context, toSiteWallTime(nextOpen, settings))}.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    } else if (topFree.isEmpty) {
      DateTime? earliest;
      for (final entry in roomEntries) {
        final next = entry.availability.nextFreeStart;
        if (next != null && (earliest == null || next.isBefore(earliest))) {
          earliest = next;
        }
      }
      final msg = earliest != null
          ? 'No rooms free now. Next free at ${formatTime(context, toSiteWallTime(earliest, settings))}.'
          : 'No rooms free for the rest of the day.';
      content = Text(
        msg,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    } else {
      final startParam =
          Uri.encodeComponent(roundUpToQuarter(now).toIso8601String());
      content = Column(
        children: [
          for (final entry in topFree) ...[
            _FreeRoomRow(
              room: entry.room,
              bookings: entry.bookings,
              availability: entry.availability,
              settings: settings,
              reason: entry.reason,
              uid: uid,
              now: now,
              onBook: () => context.go(
                '/bookings/new?roomId=${entry.room.id}&startTime=$startParam',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('Free now', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: AppSpacing.sm),
        content,
      ],
    );
  }

  Future<void> _handleMenu(BuildContext context, _HomeMenu selection) async {
    switch (selection) {
      case _HomeMenu.profile:
        if (context.mounted) context.go('/profile');
      case _HomeMenu.appearance:
        if (!context.mounted) return;
        await _showAppearanceDialog(context);
      case _HomeMenu.logout:
        final auth = context.read<AuthViewModel>();
        await confirmAndSignOut(context);
        if (!context.mounted) return;
        final message = auth.errorMessage ?? auth.infoMessage;
        if (message != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(message)));
          auth.clearMessages();
        }
    }
  }

  Future<void> _showAppearanceDialog(BuildContext context) async {
    final notifier = context.read<ThemeNotifier>();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Appearance'),
          content: RadioGroup<ThemeMode>(
            groupValue: notifier.themeMode,
            onChanged: (mode) {
              if (mode != null) {
                unawaited(notifier.setThemeMode(mode));
                Navigator.of(dialogContext).pop();
              }
            },
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<ThemeMode>(
                  value: ThemeMode.system,
                  title: Text('System'),
                ),
                RadioListTile<ThemeMode>(
                  value: ThemeMode.light,
                  title: Text('Light'),
                ),
                RadioListTile<ThemeMode>(
                  value: ThemeMode.dark,
                  title: Text('Dark'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FreeRoomRow extends StatelessWidget {
  const _FreeRoomRow({
    required this.room,
    required this.bookings,
    required this.availability,
    required this.settings,
    required this.reason,
    required this.uid,
    required this.now,
    required this.onBook,
  });

  final Room room;
  final List<Booking> bookings;
  final RoomAvailability availability;
  final AppSettings settings;
  final String? reason;
  final String? uid;
  final DateTime now;
  final VoidCallback onBook;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = bookings.where((b) =>
        b.status == BookingStatus.pending ||
        b.status == BookingStatus.confirmed);
    final ownRanges = <DayBarRange>[];
    final bookedRanges = <DayBarRange>[];
    for (final b in active) {
      final range = DayBarRange(start: b.startTime, end: b.endTime);
      if (uid != null && b.userId == uid) {
        ownRanges.add(range);
      } else {
        bookedRanges.add(range);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    room.name,
                    style: theme.textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${formatPeople(room.capacity)} · ${room.location}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    'Free until ${formatTimeNbsp(context, toSiteWallTime(availability.until!, settings))}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (reason != null)
                    Text(
                      reason!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton(
              onPressed: onBook,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              child: const Text('Book'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        DayBar(
          dayStart: availability.dayStart,
          dayEnd: availability.dayEnd,
          bookedRanges: bookedRanges,
          ownRanges: ownRanges,
          now: now,
          settings: settings,
        ),
      ],
    );
  }
}
