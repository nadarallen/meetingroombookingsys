import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/booking_validator.dart';
import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart' as db;
import '../../../../core/database/models/room.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/site_time.dart';
import '../../../../shared/widgets/day_bar.dart';
import '../../../../shared/widgets/day_bar_geometry.dart';

typedef BookingSubmit = Future<void> Function(
  Room room,
  DateTime start,
  DateTime end,
  String title,
  String? notes,
);

/// Returns the default `(start, end)` window for a new booking at [now]
/// within [settings] business hours and maximum booking length.
({DateTime start, DateTime end}) defaultBookingWindow(
  DateTime now,
  AppSettings settings,
) {
  final siteOffset = Duration(minutes: settings.siteUtcOffsetMinutes);
  DateTime toSiteWall(DateTime dt) => dt.toUtc().add(siteOffset);
  DateTime fromSiteWall(int year, int month, int day, int hour,
          [int min = 0]) =>
      DateTime.utc(year, month, day, hour, min).subtract(siteOffset).toLocal();

  final siteNow = toSiteWall(now);
  final roundedSite = roundUpToQuarter(
    DateTime.utc(
        siteNow.year, siteNow.month, siteNow.day, siteNow.hour, siteNow.minute),
  );
  final todayOpen = fromSiteWall(
    siteNow.year,
    siteNow.month,
    siteNow.day,
    settings.businessStartHour,
  );
  final todayClose = fromSiteWall(
    siteNow.year,
    siteNow.month,
    siteNow.day,
    settings.businessEndHour,
  );
  final businessMinutes = todayClose.difference(todayOpen).inMinutes;
  final defaultMinutes = [
    60,
    if (businessMinutes > 0) businessMinutes,
    settings.maxBookingMinutes,
  ].reduce((a, b) => a < b ? a : b);
  final duration = Duration(minutes: defaultMinutes);

  final rounded = fromSiteWall(
    roundedSite.year,
    roundedSite.month,
    roundedSite.day,
    roundedSite.hour,
    roundedSite.minute,
  );
  final candidateEnd = rounded.add(duration);
  final roundedDayOpen = fromSiteWall(
    roundedSite.year,
    roundedSite.month,
    roundedSite.day,
    settings.businessStartHour,
  );
  final roundedDayClose = fromSiteWall(
    roundedSite.year,
    roundedSite.month,
    roundedSite.day,
    settings.businessEndHour,
  );

  if (!rounded.isBefore(roundedDayOpen) &&
      !candidateEnd.isAfter(roundedDayClose)) {
    return (start: rounded, end: candidateEnd);
  }

  if (rounded.isBefore(todayOpen)) {
    return (start: todayOpen, end: todayOpen.add(duration));
  }

  final nextOpen = fromSiteWall(
    siteNow.year,
    siteNow.month,
    siteNow.day + 1,
    settings.businessStartHour,
  );
  return (start: nextOpen, end: nextOpen.add(duration));
}

/// The one form for creating and editing a booking.
class BookingForm extends StatefulWidget {
  const BookingForm({
    super.key,
    required this.rooms,
    required this.submitLabel,
    required this.submitIcon,
    required this.onSubmit,
    this.booking,
    this.initialRoomId,
    this.initialStart,
    this.conflictCount = 0,
    this.readOnly = false,
    this.header,
    this.footer,
    this.clock = DateTime.now,
  });

  static const presets = [30, 60, 90, 120];

  final List<Room> rooms;
  final String submitLabel;
  final IconData submitIcon;
  final BookingSubmit onSubmit;

  /// The booking being edited, or null for a new one.
  final db.Booking? booking;
  final String? initialRoomId;
  final DateTime? initialStart;
  final int conflictCount;
  final bool readOnly;
  final Widget? header;
  final Widget? footer;

  /// The current time, replaceable in tests.
  final DateTime Function() clock;

  @override
  State<BookingForm> createState() => _BookingFormState();
}

class _BookingFormState extends State<BookingForm> {
  final _formKey = GlobalKey<FormState>();
  late final _titleController =
      TextEditingController(text: widget.booking?.title ?? '');
  late final _notesController =
      TextEditingController(text: widget.booking?.notes ?? '');

  Room? _room;
  late DateTime _start;
  late DateTime _end;
  bool _saving = false;
  late bool _showNotes = widget.booking?.notes?.isNotEmpty == true;

  List<db.Booking> _dayBookings = const [];
  bool? _available;
  int _availabilityRequest = 0;

  bool _showConflictHelp = false;
  DateTime? _conflictNextFree;
  Room? _conflictAltRoom;

  @override
  void initState() {
    super.initState();
    final booking = widget.booking;
    final wanted = booking?.roomId ?? widget.initialRoomId;
    for (final room in widget.rooms) {
      if (room.id == wanted) _room = room;
    }
    final settings = _readSettings(context);
    if (booking == null) {
      _room ??= widget.rooms.firstOrNull;
      if (widget.initialStart != null) {
        final s = roundUpToQuarter(widget.initialStart!);
        final defaultMinutes = [
          60,
          settings.maxBookingMinutes,
        ].reduce((a, b) => a < b ? a : b);
        _start = s;
        _end = s.add(Duration(minutes: defaultMinutes));
      } else {
        final defaults = defaultBookingWindow(widget.clock(), settings);
        _start = defaults.start;
        _end = defaults.end;
      }
    } else {
      _start = booking.startTime;
      _end = booking.endTime;
    }
    _loadDayAndAvailability();
  }

  @override
  void didUpdateWidget(covariant BookingForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.conflictCount != oldWidget.conflictCount) {
      _handleServerConflict();
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  bool get _startInPast =>
      _start != widget.booking?.startTime && _start.isBefore(widget.clock());

  AppSettings _readSettings(BuildContext context) {
    return context.read<DatabaseSyncManager?>()?.appSettings ??
        AppSettings.defaults();
  }

  DateTime _toSiteWall(DateTime dt, AppSettings settings) =>
      toSiteWallTime(dt, settings);

  DateTime _fromSiteWall(
    int year,
    int month,
    int day,
    int hour,
    int minute,
    AppSettings settings,
  ) =>
      fromSiteWallTime(DateTime.utc(year, month, day, hour, minute), settings)
          .toLocal();

  String? _validationError(AppSettings settings) {
    if (widget.readOnly) return null;
    final existing = widget.booking;
    if (existing != null &&
        _start == existing.startTime &&
        _end == existing.endTime) {
      return null;
    }
    return BookingValidator.validate(
      start: _start,
      end: _end,
      settings: settings,
      now: widget.clock(),
      allowPastStart: _start == existing?.startTime,
    );
  }

  Future<void> _loadDayAndAvailability() async {
    final request = ++_availabilityRequest;
    final room = _room;
    _available = null;
    if (room == null || !_end.isAfter(_start)) return;
    try {
      final dbClient = context.read<LocalDatabase>();
      final allForRoom = await dbClient.getBookings(roomId: room.id);
      final settings = _readSettings(context);
      final siteStart = _toSiteWall(_start, settings);
      final dayOpen = _fromSiteWall(
        siteStart.year,
        siteStart.month,
        siteStart.day,
        0,
        0,
        settings,
      );
      final dayClose = dayOpen.add(const Duration(days: 1));
      final dayList = allForRoom
          .where((b) =>
              b.id != widget.booking?.id &&
              b.status != db.BookingStatus.cancelled &&
              b.endTime.isAfter(dayOpen) &&
              b.startTime.isBefore(dayClose))
          .toList()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));

      final conflict = dayList.any(
        (b) => b.startTime.isBefore(_end) && b.endTime.isAfter(_start),
      );
      if (mounted && request == _availabilityRequest) {
        setState(() {
          _dayBookings = dayList;
          _available = !conflict;
        });
      }
    } catch (_) {
      // Availability stays unknown; saving still checks for conflicts.
    }
  }

  Future<void> _handleServerConflict() async {
    await _loadDayAndAvailability();
    if (!mounted) return;
    final room = _room;
    final settings = _readSettings(context);
    final duration = _end.difference(_start);
    final nextFree = _findNextFreeSlot(duration, settings);

    Room? altRoom;
    if (room != null) {
      try {
        final dbClient = context.read<LocalDatabase>();
        for (final candidate in widget.rooms) {
          if (candidate.id == room.id || candidate.capacity < room.capacity) {
            continue;
          }
          final conflict = await dbClient.hasBookingConflict(
            db.Booking(
              id: widget.booking?.id ?? '',
              roomId: candidate.id,
              userId: '',
              startTime: _start,
              endTime: _end,
            ),
          );
          if (!conflict) {
            altRoom = candidate;
            break;
          }
        }
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _showConflictHelp = true;
        _conflictNextFree = nextFree;
        _conflictAltRoom = altRoom;
      });
    }
  }

  void _update(VoidCallback change) {
    setState(() {
      _showConflictHelp = false;
      change();
    });
    _loadDayAndAvailability();
  }

  DateTime? _findNextFreeSlot(Duration duration, AppSettings settings) {
    if (duration <= Duration.zero) return null;
    final siteStart = _toSiteWall(_start, settings);
    final dayOpen = _fromSiteWall(
      siteStart.year,
      siteStart.month,
      siteStart.day,
      settings.businessStartHour,
      0,
      settings,
    );
    final dayClose = _fromSiteWall(
      siteStart.year,
      siteStart.month,
      siteStart.day,
      settings.businessEndHour,
      0,
      settings,
    );
    final now = widget.clock();
    var candidate = _start.isAfter(now) ? _start : roundUpToQuarter(now);
    if (candidate.isBefore(dayOpen)) candidate = dayOpen;

    while (!candidate.add(duration).isAfter(dayClose)) {
      final candidateEnd = candidate.add(duration);
      final overlaps = _dayBookings.any(
        (b) =>
            b.startTime.isBefore(candidateEnd) && b.endTime.isAfter(candidate),
      );
      if (!overlaps) return candidate;
      candidate = candidate.add(const Duration(minutes: 15));
    }
    return null;
  }

  String _availabilityLabel(BuildContext context) {
    if (_available == true) return 'Free at this time';
    final overlapping = _dayBookings.where(
      (b) => b.startTime.isBefore(_end) && b.endTime.isAfter(_start),
    );
    if (overlapping.isEmpty) return 'Booked at this time';
    final first = overlapping.first;
    final settings = _readSettings(context);
    final siteTime = _toSiteWall(first.startTime, settings);
    return 'Booked from ${formatTime(context, siteTime)}';
  }

  Future<void> _pickStartTime() async {
    final settings = _readSettings(context);
    final siteStart = _toSiteWall(_start, settings);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: siteStart.hour, minute: siteStart.minute),
    );
    if (picked == null || !mounted) return;
    final rounded = roundUpToQuarter(
      DateTime.utc(
        siteStart.year,
        siteStart.month,
        siteStart.day,
        picked.hour,
        picked.minute,
      ),
    );
    final newStart = _fromSiteWall(
      rounded.year,
      rounded.month,
      rounded.day,
      rounded.hour,
      rounded.minute,
      settings,
    );
    final length = _end.difference(_start);
    _update(() {
      _start = newStart;
      _end = newStart.add(
        length > Duration.zero ? length : const Duration(hours: 1),
      );
    });
  }

  Future<void> _pickEndTime() async {
    final settings = _readSettings(context);
    final siteEnd = _toSiteWall(_end, settings);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: siteEnd.hour, minute: siteEnd.minute),
    );
    if (picked == null || !mounted) return;
    final rounded = roundUpToQuarter(
      DateTime.utc(
        siteEnd.year,
        siteEnd.month,
        siteEnd.day,
        picked.hour,
        picked.minute,
      ),
    );
    final newEnd = _fromSiteWall(
      rounded.year,
      rounded.month,
      rounded.day,
      rounded.hour,
      rounded.minute,
      settings,
    );
    _update(() => _end = newEnd);
  }

  String _formatDurationLabel(int minutes) {
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final mins = minutes % 60;
    if (mins == 0) return '$hours h';
    return '$hours h $mins';
  }

  Future<void> _submit() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final room = _room;
    if (room == null) return;
    if (_startInPast || _validationError(_readSettings(context)) != null) {
      setState(() {});
      return;
    }
    setState(() => _saving = true);
    final notes = _notesController.text.trim();
    try {
      await widget.onSubmit(
        room,
        _start,
        _end,
        _titleController.text.trim(),
        notes.isEmpty ? null : notes,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = _readSettings(context);
    final validationError = _validationError(settings);
    final enabled = !widget.readOnly && !_saving;
    final room = _room;
    const gap = SizedBox(height: AppSpacing.lg);

    final now = widget.clock();
    final siteNow = _toSiteWall(now, settings);
    final todayWall = DateTime.utc(siteNow.year, siteNow.month, siteNow.day);
    final horizon = settings.bookingHorizonDays;
    final days = List<DateTime>.generate(
      horizon + 1,
      (i) => todayWall.add(Duration(days: i)),
    );

    final siteStart = _toSiteWall(_start, settings);
    final siteEnd = _toSiteWall(_end, settings);
    final durationMinutes = _end.difference(_start).inMinutes;
    final allowedPresets = [
      for (final m in BookingForm.presets)
        if (m <= settings.maxBookingMinutes) m,
    ];
    final isPreset = allowedPresets.contains(durationMinutes);

    final dayOpen = _fromSiteWall(
      siteStart.year,
      siteStart.month,
      siteStart.day,
      settings.businessStartHour,
      0,
      settings,
    );
    final dayClose = _fromSiteWall(
      siteStart.year,
      siteStart.month,
      siteStart.day,
      settings.businessEndHour,
      0,
      settings,
    );

    final nextFree = _available == false
        ? _findNextFreeSlot(_end.difference(_start), settings)
        : null;

    String? disabledReason;
    if (!widget.readOnly) {
      if (room == null) {
        disabledReason = 'Select a room';
      } else if (!_end.isAfter(_start)) {
        disabledReason = 'Choose an end after the start.';
      } else if (_startInPast) {
        disabledReason = 'Pick a start time that is not in the past.';
      } else if (validationError != null) {
        disabledReason = validationError;
      } else if (_available == false) {
        disabledReason = '${room.name} is already booked at this time';
      }
    }

    final canSubmit = enabled && disabledReason == null;

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.header != null) ...[widget.header!, gap],
                      if (_showConflictHelp) ...[
                        Card(
                          color: theme.colorScheme.errorContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Someone else booked this time first.',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: theme.colorScheme.onErrorContainer,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                Wrap(
                                  spacing: AppSpacing.sm,
                                  children: [
                                    if (_conflictNextFree != null)
                                      TextButton(
                                        onPressed: () {
                                          final d = _end.difference(_start);
                                          _update(() {
                                            _start = _conflictNextFree!;
                                            _end = _conflictNextFree!.add(d);
                                          });
                                        },
                                        child: Text(
                                          'Next free: ${formatTime(context, _toSiteWall(_conflictNextFree!, settings))}',
                                        ),
                                      ),
                                    if (_conflictAltRoom != null)
                                      TextButton(
                                        onPressed: () => _update(
                                            () => _room = _conflictAltRoom),
                                        child: Text(
                                            'Try ${_conflictAltRoom!.name}'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        gap,
                      ],
                      // 1. Room
                      DropdownButtonFormField<Room>(
                        initialValue: room,
                        isExpanded: true,
                        itemHeight: null,
                        decoration: InputDecoration(
                          labelText: 'Room',
                          helperText: room == null
                              ? null
                              : '${formatPeople(room.capacity)} · ${room.location}',
                          helperMaxLines: 3,
                        ),
                        selectedItemBuilder: (context) => [
                          for (final item in widget.rooms)
                            Text(item.name,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                        ],
                        items: [
                          for (final item in widget.rooms)
                            DropdownMenuItem<Room>(
                              value: item,
                              child: Text(item.name,
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: enabled
                            ? (value) => _update(() => _room = value)
                            : null,
                        validator: (value) =>
                            value == null ? 'Select a room' : null,
                      ),
                      gap,
                      // 2. Day
                      Text('Day', style: theme.textTheme.titleSmall),
                      const SizedBox(height: AppSpacing.xs),
                      SizedBox(
                        height: 48,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: days.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: AppSpacing.xs),
                          itemBuilder: (context, index) {
                            final day = days[index];
                            final isSelected = day.year == siteStart.year &&
                                day.month == siteStart.month &&
                                day.day == siteStart.day;
                            final label = index == 0
                                ? 'Today'
                                : formatDay(day, now: todayWall);
                            return ChoiceChip(
                              label: Text(label),
                              selected: isSelected,
                              onSelected: enabled
                                  ? (_) {
                                      final len = _end.difference(_start);
                                      final newStart = _fromSiteWall(
                                        day.year,
                                        day.month,
                                        day.day,
                                        siteStart.hour,
                                        siteStart.minute,
                                        settings,
                                      );
                                      _update(() {
                                        _start = newStart;
                                        _end = newStart.add(len);
                                      });
                                    }
                                  : null,
                            );
                          },
                        ),
                      ),
                      gap,
                      // 3. Start
                      MergeSemantics(
                        child: Semantics(
                          button: true,
                          enabled: enabled,
                          child: InkWell(
                            onTap: enabled ? _pickStartTime : null,
                            borderRadius: BorderRadius.circular(AppSpacing.md),
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: 'Start',
                                errorText: !widget.readOnly && _startInPast
                                    ? 'Start time is in the past.'
                                    : null,
                                enabled: enabled,
                                suffixIcon: const Icon(Icons.access_time),
                              ),
                              child: Text(formatTime(context, siteStart)),
                            ),
                          ),
                        ),
                      ),
                      gap,
                      // 4. Length
                      Text('Length', style: theme.textTheme.titleSmall),
                      const SizedBox(height: AppSpacing.xs),
                      Wrap(
                        spacing: AppSpacing.xs,
                        runSpacing: AppSpacing.xs,
                        children: [
                          for (final minutes in allowedPresets)
                            ChoiceChip(
                              label: Text(_formatDurationLabel(minutes)),
                              labelPadding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              selected: durationMinutes == minutes,
                              onSelected: enabled
                                  ? (_) => _update(() => _end =
                                      _start.add(Duration(minutes: minutes)))
                                  : null,
                            ),
                          ChoiceChip(
                            label: const Text('Other'),
                            labelPadding:
                                const EdgeInsets.symmetric(horizontal: 4),
                            materialTapTargetSize: MaterialTapTargetSize.padded,
                            selected: !isPreset,
                            onSelected: enabled ? (_) => _pickEndTime() : null,
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      // Summary line in words
                      Text(
                        '${formatDay(siteStart, now: todayWall)}, '
                        '${formatRange(context, siteStart, siteEnd)}',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      // DayBar + availability in words
                      if (room != null) ...[
                        DayBar(
                          dayStart: dayOpen,
                          dayEnd: dayClose,
                          bookedRanges: [
                            for (final b in _dayBookings)
                              DayBarRange(start: b.startTime, end: b.endTime),
                          ],
                          ownRanges: [
                            if (_end.isAfter(_start))
                              DayBarRange(start: _start, end: _end),
                          ],
                          now: now,
                          settings: settings,
                        ),
                        if (_available != null) ...[
                          const SizedBox(height: AppSpacing.xs),
                          Semantics(
                            liveRegion: true,
                            child: Row(
                              children: [
                                Icon(
                                  _available!
                                      ? Icons.check_circle_outline
                                      : Icons.circle,
                                  size: 14,
                                  color: _available!
                                      ? theme.colorScheme.onSurfaceVariant
                                      : theme.colorScheme.error,
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Expanded(
                                  child: Text(
                                    _availabilityLabel(context),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: _available!
                                          ? theme.colorScheme.onSurfaceVariant
                                          : theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                                if (_available == false && nextFree != null)
                                  TextButton(
                                    onPressed: enabled
                                        ? () {
                                            final d = _end.difference(_start);
                                            _update(() {
                                              _start = nextFree;
                                              _end = nextFree.add(d);
                                            });
                                          }
                                        : null,
                                    child: const Text('Next free time'),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                      gap,
                      // 5. Title (optional, no autofocus)
                      TextFormField(
                        controller: _titleController,
                        enabled: enabled,
                        autofocus: false,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                            labelText: 'Title (optional)'),
                      ),
                      gap,
                      // 6. Notes (closed behind "Add notes" when empty)
                      if (!_showNotes && _notesController.text.isEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: enabled
                                ? () => setState(() => _showNotes = true)
                                : null,
                            icon: const Icon(Icons.note_add_outlined),
                            label: const Text('Add notes'),
                          ),
                        )
                      else
                        TextFormField(
                          controller: _notesController,
                          enabled: enabled,
                          maxLines: 3,
                          decoration: const InputDecoration(
                              labelText: 'Notes (optional)'),
                        ),
                      if (widget.footer != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        widget.footer!,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!widget.readOnly)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (disabledReason != null) ...[
                      Text(
                        disabledReason,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                    ],
                    FilledButton.icon(
                      onPressed: canSubmit ? _submit : null,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                semanticsLabel: 'Saving',
                              ),
                            )
                          : Icon(widget.submitIcon),
                      label: Text(widget.submitLabel),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
