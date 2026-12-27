import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/room.dart';

class AdminSettingsTab extends StatefulWidget {
  const AdminSettingsTab({super.key});

  @override
  State<AdminSettingsTab> createState() => _AdminSettingsTabState();
}

class _AdminSettingsTabState extends State<AdminSettingsTab> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _startHourController;
  late final TextEditingController _endHourController;
  late final TextEditingController _maxMinutesController;
  late final TextEditingController _horizonDaysController;
  late final TextEditingController _checkInWindowController;
  late final TextEditingController _reminderController;

  ConfirmationMode _confirmationMode = ConfirmationMode.autoConfirmCheckIn;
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
    final settings = context.read<DatabaseSyncManager?>()?.appSettings ??
        AppSettings.defaults();
    if (!mounted) return;
    setState(() {
      _confirmationMode = settings.confirmationMode;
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
      confirmationMode: _confirmationMode,
      checkInWindowMinutes: int.parse(_checkInWindowController.text.trim()),
      reminderMinutesBefore: int.parse(_reminderController.text.trim()),
      updatedAt: DateTime.now().toUtc(),
    );

    setState(() => _saving = true);
    try {
      final syncManager = context.read<DatabaseSyncManager?>();
      if (syncManager != null) {
        await syncManager.updateAppSettings(updated);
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
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear Local Database'),
        content: const Text(
          'Clear cached rooms, bookings, users, and amenities on this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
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
              'Booking policy',
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<ConfirmationMode>(
              initialValue: _confirmationMode,
              isExpanded: true,
              itemHeight: null,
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
            _FieldPair(
              first: TextFormField(
                controller: _startHourController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Open hour (0-23)',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _intValidator(v, 0, 23, 'Open hour'),
              ),
              second: TextFormField(
                controller: _endHourController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Close hour (1-24)',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _intValidator(v, 1, 24, 'Close hour'),
              ),
            ),
            const SizedBox(height: 12),
            _FieldPair(
              first: TextFormField(
                controller: _maxMinutesController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Max booking (min)',
                  helperText:
                      'Counted in 15-minute slots. Applies to admins too.',
                  helperMaxLines: 3,
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    _intValidator(v, 15, 1440, 'Max booking minutes'),
              ),
              second: TextFormField(
                controller: _horizonDaysController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Booking horizon (days)',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _intValidator(v, 1, 365, 'Booking horizon'),
              ),
            ),
            const SizedBox(height: 12),
            _FieldPair(
              first: TextFormField(
                controller: _checkInWindowController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Check-in window (min)',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _intValidator(v, 5, 60, 'Check-in window'),
              ),
              second: TextFormField(
                controller: _reminderController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Reminder lead (min)',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => _intValidator(v, 5, 120, 'Reminder lead'),
              ),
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

class _FieldPair extends StatelessWidget {
  const _FieldPair({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    final stackVertically = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (stackVertically || constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              const SizedBox(height: 12),
              second,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: 12),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}
