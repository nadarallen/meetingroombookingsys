import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/app_user.dart';
import '../../../../core/utils/site_time.dart';

class BroadcastNotificationPage extends StatefulWidget {
  const BroadcastNotificationPage({super.key});

  @override
  State<BroadcastNotificationPage> createState() =>
      _BroadcastNotificationPageState();
}

class _BroadcastNotificationPageState extends State<BroadcastNotificationPage> {
  final _messageController = TextEditingController();
  final _titleController = TextEditingController();
  String _selectedTarget = 'all';
  String _selectedDepartment = 'All';
  DateTime? _scheduledTime;
  bool _isScheduled = false;
  bool _sending = false;

  List<String> _departments = ['All'];
  List<AppUser> _users = [];

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final localDatabase = context.read<LocalDatabase>();
      final users = await localDatabase.getUsers();
      if (!mounted) return;
      setState(() {
        _users = users;
        _departments = [
          'All',
          ...users
              .map((u) => u.department)
              .where((d) => d != null && d.isNotEmpty)
              .cast<String>()
              .toSet(),
        ];
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to load users.')),
        );
      }
    }
  }

  List<AppUser> get _targetUsers {
    switch (_selectedTarget) {
      case 'all':
        return _users.where((u) => u.isActive).toList();
      case 'department':
        return _users
            .where((u) => u.isActive && u.department == _selectedDepartment)
            .toList();
      case 'admin':
        return _users.where((u) => u.isActive && u.role == 'admin').toList();
      default:
        return [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Broadcast Notification'),
        actions: [
          IconButton(
            tooltip: 'Send simulated broadcast',
            onPressed: _sending ? null : _sendNotification,
            icon: _sending
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSimulatedBanner(colorScheme),
            const SizedBox(height: 16),
            _buildTargetSelection(),
            const SizedBox(height: 24),
            _buildMessageForm(colorScheme),
            const SizedBox(height: 24),
            _buildSchedulingOptions(),
            const SizedBox(height: 24),
            _buildPreview(colorScheme),
          ],
        ),
      ),
    );
  }

  Widget _buildSimulatedBanner(ColorScheme colorScheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: colorScheme.onSecondaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Simulated: no notification is sent. Messages stay on this device.',
              style: TextStyle(color: colorScheme.onSecondaryContainer),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTargetSelection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: RadioGroup<String>(
          groupValue: _selectedTarget,
          onChanged: (value) {
            if (value != null) {
              setState(() => _selectedTarget = value);
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Target Audience',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              RadioListTile<String>(
                title: const Text('All Users'),
                subtitle: Text(
                    '${_users.where((u) => u.isActive).length} active users'),
                value: 'all',
              ),
              RadioListTile<String>(
                title: const Text('Specific Department'),
                subtitle: Text('${_targetUsers.length} users'),
                value: 'department',
              ),
              if (_selectedTarget == 'department') ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _departments.contains(_selectedDepartment)
                      ? _selectedDepartment
                      : 'All',
                  decoration: const InputDecoration(
                    labelText: 'Department',
                    border: OutlineInputBorder(),
                  ),
                  items: _departments
                      .map((dept) => DropdownMenuItem(
                            value: dept,
                            child: Text(dept),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _selectedDepartment = value);
                    }
                  },
                ),
              ],
              RadioListTile<String>(
                title: const Text('Admins Only'),
                subtitle: Text(
                    '${_users.where((u) => u.isActive && u.role == 'admin').length} admin users'),
                value: 'admin',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessageForm(ColorScheme colorScheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Message Content',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title',
                border: OutlineInputBorder(),
                hintText: 'Enter notification title',
              ),
              maxLength: 100,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _messageController,
              decoration: const InputDecoration(
                labelText: 'Message',
                border: OutlineInputBorder(),
                hintText: 'Enter your message here...',
                alignLabelWithHint: true,
              ),
              maxLines: 5,
              maxLength: 500,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Text(
              '${_messageController.text.length}/500 characters',
              style: TextStyle(
                color: _messageController.text.length > 500
                    ? colorScheme.error
                    : colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSchedulingOptions() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Scheduling',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              title: const Text('Schedule for later'),
              subtitle: const Text('Simulate a scheduled delivery time'),
              value: _isScheduled,
              onChanged: (value) => setState(() => _isScheduled = value),
            ),
            if (_isScheduled) ...[
              const SizedBox(height: 16),
              ListTile(
                leading: const Icon(Icons.schedule),
                title: Text(_scheduledTime != null
                    ? 'Scheduled for ${_formatDateTime(_scheduledTime!)}'
                    : 'Select date and time'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _selectScheduledTime,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPreview(ColorScheme colorScheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Preview',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _titleController.text.isEmpty
                        ? 'Notification Title'
                        : _titleController.text,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _messageController.text.isEmpty
                        ? 'Your message will appear here...'
                        : _messageController.text,
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'To: ${_getTargetDescription()}',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_isScheduled && _scheduledTime != null)
                    Text(
                      'Scheduled: ${_formatDateTime(_scheduledTime!)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _getTargetDescription() {
    switch (_selectedTarget) {
      case 'all':
        return 'All Users (${_users.where((u) => u.isActive).length})';
      case 'department':
        return '$_selectedDepartment Department (${_targetUsers.length})';
      case 'admin':
        return 'Admins Only (${_users.where((u) => u.isActive && u.role == 'admin').length})';
      default:
        return 'Unknown';
    }
  }

  String _formatDateTime(DateTime dateTime) {
    final settings = context.read<DatabaseSyncManager?>()?.appSettings ??
        AppSettings.defaults();
    return formatBroadcastDateTime(dateTime, settings);
  }

  Future<void> _selectScheduledTime() async {
    final settings = context.read<DatabaseSyncManager?>()?.appSettings ??
        AppSettings.defaults();
    final now = DateTime.now();
    final siteNow = toSiteWallTime(now, settings);
    final initialWall = _scheduledTime != null
        ? toSiteWallTime(_scheduledTime!, settings)
        : siteNow;
    final date = await showDatePicker(
      context: context,
      initialDate: initialWall,
      firstDate: siteNow,
      lastDate: siteNow.add(const Duration(days: 30)),
    );

    if (date != null && mounted) {
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(initialWall),
      );

      if (time != null && mounted) {
        final picked = fromSiteWallTime(
          DateTime.utc(date.year, date.month, date.day, time.hour, time.minute),
          settings,
        );
        if (picked.isBefore(now)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Scheduled time must be in the future'),
            ),
          );
          return;
        }
        setState(() {
          _scheduledTime = picked;
        });
      }
    }
  }

  Future<void> _sendNotification() async {
    if (_titleController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a title')),
      );
      return;
    }

    if (_messageController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a message')),
      );
      return;
    }

    if (_isScheduled && _scheduledTime == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a scheduled time')),
      );
      return;
    }

    setState(() => _sending = true);

    try {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isScheduled
                  ? 'Simulated: notification scheduled locally (not sent).'
                  : 'Simulated: notification previewed locally (not sent).',
            ),
          ),
        );

        _titleController.clear();
        _messageController.clear();
        setState(() {
          _isScheduled = false;
          _scheduledTime = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }
}

/// Formats [dateTime] in the site's configured wall-clock time.
String formatBroadcastDateTime(DateTime dateTime, [AppSettings? settings]) {
  final wall = toSiteWallTime(dateTime, settings ?? AppSettings.defaults());
  return '${wall.day}/${wall.month}/${wall.year} at ${wall.hour}:${wall.minute.toString().padLeft(2, '0')}';
}
