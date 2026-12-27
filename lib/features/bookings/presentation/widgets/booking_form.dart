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
    DateTime(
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
    this.readOnly = false,
    this.header,
    this.footer,
    this.clock = DateTime.now,
  });

  static const presets = [30, 60, 90];

  final List<Room> rooms;
  final String submitLabel;
  final IconData submitIcon;
  final BookingSubmit onSubmit;

  /// The booking being edited, or null for a new one.
  final db.Booking? booking;
  final String? initialRoomId;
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

  /// Null while unknown.
  bool? _available;
  int _availabilityRequest = 0;

  @override
  void initState() {
    super.initState();
    final booking = widget.booking;
    final wanted = booking?.roomId ?? widget.initialRoomId;
    for (final room in widget.rooms) {
      if (room.id == wanted) _room = room;
    }
    if (booking == null) {
      _room ??= widget.rooms.firstOrNull;
      final defaults =
          defaultBookingWindow(widget.clock(), _readSettings(context));
      _start = defaults.start;
      _end = defaults.end;
    } else {
      _start = booking.startTime;
      _end = booking.endTime;
    }
    _checkAvailability();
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

  Future<void> _checkAvailability() async {
    final request = ++_availabilityRequest;
    final room = _room;
    _available = null;
    if (widget.readOnly || room == null || !_end.isAfter(_start)) return;
    try {
      final conflict = await context.read<LocalDatabase>().hasBookingConflict(
            db.Booking(
              id: widget.booking?.id ?? '',
              roomId: room.id,
              userId: '',
              startTime: _start,
              endTime: _end,
            ),
          );
      if (mounted && request == _availabilityRequest) {
        setState(() => _available = !conflict);
      }
    } catch (_) {
      // Availability stays unknown; saving still checks for conflicts.
    }
  }

  void _update(VoidCallback change) {
    setState(() {
      change();
      _checkAvailability();
    });
  }

  Future<DateTime?> _pickDateTime(DateTime initial) async {
    final today = DateUtils.dateOnly(widget.clock());
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(today) ? today : initial,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return null;
    return roundUpToQuarter(
      DateTime(date.year, date.month, date.day, time.hour, time.minute),
    );
  }

  Future<void> _pickStart() async {
    final picked = await _pickDateTime(_start);
    if (picked == null || !mounted) return;
    final length = _end.difference(_start);
    _update(() {
      _start = picked;
      _end = picked.add(
        length > Duration.zero ? length : const Duration(hours: 1),
      );
    });
  }

  Future<void> _pickEnd() async {
    final picked = await _pickDateTime(_end);
    if (picked == null || !mounted) return;
    _update(() => _end = picked);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _submit() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final room = _room;
    if (room == null) return;
    if (!_end.isAfter(_start)) {
      _showMessage('End time must be after start time.');
      return;
    }
    if (_startInPast) {
      setState(() {});
      _showMessage('Pick a start time that is not in the past.');
      return;
    }
    final validationError = _validationError(_readSettings(context));
    if (validationError != null) {
      setState(() {});
      _showMessage(validationError);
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

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.header != null) ...[widget.header!, gap],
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
                  onChanged:
                      enabled ? (value) => _update(() => _room = value) : null,
                  validator: (value) => value == null ? 'Select a room' : null,
                ),
                gap,
                TextFormField(
                  controller: _titleController,
                  enabled: enabled,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Title'),
                  validator: (value) => (value == null || value.trim().isEmpty)
                      ? 'Provide a title'
                      : null,
                ),
                gap,
                _DateTimeField(
                  label: 'Start',
                  value: _start,
                  errorText: !widget.readOnly && _startInPast
                      ? 'Start time is in the past.'
                      : null,
                  onTap: enabled ? _pickStart : null,
                ),
                gap,
                Text('Duration', style: theme.textTheme.titleSmall),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final minutes in BookingForm.presets)
                      ChoiceChip(
                        label: Text('$minutes min'),
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        selected: _end.difference(_start).inMinutes == minutes,
                        onSelected: enabled &&
                                minutes <= settings.maxBookingMinutes
                            ? (_) => _update(() =>
                                _end = _start.add(Duration(minutes: minutes)))
                            : null,
                      ),
                  ],
                ),
                gap,
                _DateTimeField(
                  label: 'End',
                  value: _end,
                  errorText: _end.isAfter(_start)
                      ? null
                      : 'Choose an end after the start.',
                  onTap: enabled ? _pickEnd : null,
                ),
                if (validationError != null &&
                    !_startInPast &&
                    _end.isAfter(_start)) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      validationError,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
                if (validationError == null &&
                    _available != null &&
                    room != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _Availability(room: room, available: _available!),
                ],
                gap,
                TextFormField(
                  controller: _notesController,
                  enabled: enabled,
                  maxLines: 3,
                  decoration:
                      const InputDecoration(labelText: 'Notes (optional)'),
                ),
                if (!widget.readOnly) ...[
                  const SizedBox(height: AppSpacing.xl),
                  ElevatedButton.icon(
                    onPressed: _saving ? null : _submit,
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
                if (widget.footer != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  widget.footer!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Availability extends StatelessWidget {
  const _Availability({required this.room, required this.available});

  final Room room;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = available ? scheme.onSurface : scheme.error;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            available ? Icons.event_available : Icons.event_busy,
            color: color,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              available
                  ? 'Available at this time'
                  : '${room.name} is already booked at this time',
              style: TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _DateTimeField extends StatelessWidget {
  const _DateTimeField({
    required this.label,
    required this.value,
    required this.onTap,
    this.errorText,
  });

  final String label;
  final DateTime value;
  final String? errorText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppSpacing.md),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              errorText: errorText,
              errorMaxLines: 3,
              enabled: onTap != null,
              suffixIcon: const Icon(Icons.calendar_today),
            ),
            child: Text(formatDayTime(context, value)),
          ),
        ),
      ),
    );
  }
}
