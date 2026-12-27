import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/local_database.dart';
import '../../../../core/theme/theme_notifier.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../domain/entities/user_profile.dart';
import '../viewmodels/auth_view_model.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;
  late final TextEditingController _employeeIdController;
  late final TextEditingController _departmentController;
  bool _controllersInitialized = false;
  bool _editing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeInitControllers();
  }

  void _maybeInitControllers() {
    if (_controllersInitialized) return;
    final user = context.read<AuthViewModel>().user;
    if (user == null) return;

    _nameController = TextEditingController(text: user.fullName);
    _emailController = TextEditingController(text: user.email);
    _employeeIdController = TextEditingController(text: user.employeeId);
    _departmentController = TextEditingController(text: user.department);
    _controllersInitialized = true;
  }

  @override
  void dispose() {
    if (_controllersInitialized) {
      _nameController.dispose();
      _emailController.dispose();
      _employeeIdController.dispose();
      _departmentController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    ThemeNotifier? themeNotifier;
    try {
      themeNotifier = context.watch<ThemeNotifier>();
    } on ProviderNotFoundException {
      themeNotifier = null;
    }

    if (!auth.isInitialized) {
      return const Scaffold(body: AppLoading());
    }

    final user = auth.user;
    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('No profile loaded. Please sign in.')),
      );
    }

    if (!_controllersInitialized) {
      _maybeInitControllers();
    }

    final updating = auth.isBusy(AuthOperation.updateProfile);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          IconButton(
            tooltip: _editing ? 'Cancel' : 'Edit',
            onPressed: () {
              if (updating) return;
              setState(() {
                _editing = !_editing;
                if (!_editing) {
                  _resetFields(user);
                }
              });
            },
            icon: Icon(_editing ? Icons.close : Icons.edit),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Account', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              if (!_editing) ...[
                _FactRow(label: 'Full name', value: user.fullName),
                _FactRow(label: 'Email', value: user.email),
                _FactRow(label: 'Employee ID', value: user.employeeId),
                _FactRow(label: 'Department', value: user.department),
                _FactRow(
                  label: 'Role',
                  value: user.isAdmin ? 'Admin' : 'Member',
                ),
              ] else ...[
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(labelText: 'Full name'),
                  textCapitalization: TextCapitalization.words,
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Full name is required'
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _emailController,
                  decoration: const InputDecoration(labelText: 'Email'),
                  readOnly: true,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _employeeIdController,
                  decoration: const InputDecoration(labelText: 'Employee ID'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Employee ID is required'
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _departmentController,
                  decoration: const InputDecoration(labelText: 'Department'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Department is required'
                      : null,
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: updating ? null : () => _save(user),
                    icon: updating
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(updating ? 'Saving...' : 'Save changes'),
                  ),
                ),
              ],
              if (auth.errorMessage != null) ...[
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    auth.errorMessage!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 16),
              Text('Security', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline),
                title: const Text('Change password'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showChangePasswordDialog(),
              ),
              if (themeNotifier != null) ...[
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                Text(
                  'Appearance',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(
                      value: ThemeMode.system,
                      label: Text('System'),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text('Light'),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text('Dark'),
                    ),
                  ],
                  selected: {themeNotifier.themeMode},
                  onSelectionChanged: (selection) {
                    themeNotifier?.setThemeMode(selection.first);
                  },
                ),
              ],
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: auth.isBusy(AuthOperation.logout)
                      ? null
                      : _confirmSignOut,
                  icon: const Icon(Icons.logout),
                  label: const Text('Sign out'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _resetFields(UserProfile user) {
    _nameController.text = user.fullName;
    _emailController.text = user.email;
    _employeeIdController.text = user.employeeId;
    _departmentController.text = user.department;
  }

  Future<void> _save(UserProfile current) async {
    if (!_formKey.currentState!.validate()) return;

    final updated = current.copyWith(
      fullName: _nameController.text.trim(),
      employeeId: _employeeIdController.text.trim(),
      department: _departmentController.text.trim(),
    );

    final auth = context.read<AuthViewModel>();
    final success = await auth.updateProfile(updated);

    if (!mounted) return;
    if (success && auth.infoMessage != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(auth.infoMessage!)));
      auth.clearMessages();
    }

    if (success) {
      setState(() => _editing = false);
    }
  }

  Future<void> _showChangePasswordDialog() async {
    final result =
        await showDialog<({String currentPassword, String newPassword})>(
      context: context,
      builder: (_) => const _ChangePasswordDialog(),
    );
    if (result == null || !mounted) return;

    final auth = context.read<AuthViewModel>();
    final ok = await auth.changePassword(
      result.currentPassword,
      result.newPassword,
    );
    if (!mounted) return;
    if (ok && auth.infoMessage != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(auth.infoMessage!)));
      auth.clearMessages();
    }
  }

  Future<void> _confirmSignOut() async {
    LocalDatabase? db;
    try {
      db = context.read<LocalDatabase>();
    } on ProviderNotFoundException {
      db = null;
    }

    final pending = db == null ? const [] : await db.getPendingBookings();
    if (!mounted) return;

    if (pending.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Unsent bookings'),
          content: Text(
            'You have ${pending.length} booking(s) waiting to be sent. '
            'Signing out removes them from this phone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Sign out'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    await context.read<AuthViewModel>().logout();
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 2),
          Text(value, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  bool _obscureCurrent = true;
  bool _obscureNew = true;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change password'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _currentController,
                decoration: InputDecoration(
                  labelText: 'Current password',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureCurrent ? Icons.visibility_off : Icons.visibility,
                    ),
                    tooltip:
                        _obscureCurrent ? 'Show password' : 'Hide password',
                    onPressed: () =>
                        setState(() => _obscureCurrent = !_obscureCurrent),
                  ),
                ),
                obscureText: _obscureCurrent,
                validator: (value) => value == null || value.isEmpty
                    ? 'Current password is required'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _newController,
                decoration: InputDecoration(
                  labelText: 'New password',
                  helperText: '10 to 128 characters',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureNew ? Icons.visibility_off : Icons.visibility,
                    ),
                    tooltip: _obscureNew ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _obscureNew = !_obscureNew),
                  ),
                ),
                obscureText: _obscureNew,
                validator: (value) {
                  if (value == null || value.length < 10) {
                    return 'New password must be at least 10 characters';
                  }
                  if (value.length > 128) {
                    return 'New password must be at most 128 characters';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState?.validate() ?? false) {
              Navigator.of(context).pop((
                currentPassword: _currentController.text,
                newPassword: _newController.text,
              ));
            }
          },
          child: const Text('Update'),
        ),
      ],
    );
  }
}
