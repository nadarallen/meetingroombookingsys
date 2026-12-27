import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_user.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/network/api_client.dart';
import '../../../../features/auth/presentation/viewmodels/auth_view_model.dart';

class UserManagementPage extends StatefulWidget {
  const UserManagementPage({super.key});

  @override
  State<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends State<UserManagementPage> {
  static const int _pageSize = 50;
  int _visibleCount = _pageSize;

  List<AppUser> _users = [];
  List<AppUser> _filteredUsers = [];
  Map<String, _UserBookingStats> _bookingStats = {};
  bool _loading = false;
  bool _refreshing = false;
  String? _error;
  String _searchQuery = '';
  String _selectedDepartment = 'All';
  String _selectedRole = 'All';
  bool _showInactiveOnly = false;
  bool _creatingResetCode = false;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final localDatabase = context.read<LocalDatabase>();
      final users = await localDatabase.getUsers();
      final bookings = await localDatabase.getBookings();
      final stats = <String, _UserBookingStats>{};
      for (final booking in bookings) {
        final prev = stats[booking.userId] ?? const _UserBookingStats();
        stats[booking.userId] = _UserBookingStats(
          totalBookings: prev.totalBookings + 1,
          noShows:
              prev.noShows + (booking.status == BookingStatus.noShow ? 1 : 0),
        );
      }
      if (!mounted) return;
      setState(() {
        _users = users;
        _bookingStats = stats;
        _applyFilters();
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to load users.');
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _refreshFromCloud() async {
    setState(() => _refreshing = true);
    try {
      final syncManager = context.read<DatabaseSyncManager?>();
      if (syncManager != null) {
        await syncManager.syncFromCloud();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Could not refresh from cloud; showing cached users.'),
          ),
        );
      }
    } finally {
      await _loadUsers();
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  void _applyFilters() {
    final query = _searchQuery.trim().toLowerCase();
    _filteredUsers = _users.where((user) {
      final name = _displayName(user).toLowerCase();
      final matchesSearch = query.isEmpty ||
          name.contains(query) ||
          user.email.toLowerCase().contains(query) ||
          (user.department?.toLowerCase().contains(query) ?? false);

      final matchesDepartment = _selectedDepartment == 'All' ||
          user.department == _selectedDepartment;

      final matchesRole = _selectedRole == 'All' || user.role == _selectedRole;

      final matchesStatus = !_showInactiveOnly || !user.isActive;

      return matchesSearch && matchesDepartment && matchesRole && matchesStatus;
    }).toList();
  }

  String _displayName(AppUser user) {
    final name = user.displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return user.email;
  }

  int get _activeAdminCount =>
      _users.where((u) => u.role == 'admin' && u.isActive).length;

  int get _totalAdminCount => _users.where((u) => u.role == 'admin').length;

  List<String> get _departments {
    final departments = _users
        .map((u) => u.department)
        .where((d) => d != null && d.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();
    departments.sort();
    return ['All', ...departments];
  }

  List<String> get _roles {
    final roles = _users.map((u) => u.role).toSet().toList();
    if (!roles.contains('member')) roles.add('member');
    if (!roles.contains('admin')) roles.add('admin');
    roles.sort();
    return ['All', ...roles];
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final currentUserId = context.watch<AuthViewModel?>()?.user?.uid;

    return Column(
      children: [
        _buildFilters(colorScheme),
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
                              onPressed: _loadUsers,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _filteredUsers.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.people_outline,
                                  size: 64,
                                  color: colorScheme.onSurfaceVariant),
                              const SizedBox(height: 16),
                              const Text('No users found'),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: (_filteredUsers.length > _visibleCount)
                              ? _visibleCount + 1
                              : _filteredUsers.length,
                          itemBuilder: (context, index) {
                            if (index == _visibleCount) {
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                child: Center(
                                  child: OutlinedButton(
                                    onPressed: () => setState(
                                      () => _visibleCount += _pageSize,
                                    ),
                                    child: Text(
                                      'Show more (${_filteredUsers.length - _visibleCount} remaining)',
                                    ),
                                  ),
                                ),
                              );
                            }
                            final user = _filteredUsers[index];
                            final stats = _bookingStats[user.id] ??
                                const _UserBookingStats();
                            return _UserCard(
                              user: user,
                              displayName: _displayName(user),
                              stats: stats,
                              isSelf: currentUserId == user.id,
                              onToggleRole: () =>
                                  _confirmAndToggleRole(user, currentUserId),
                              onToggleActive: () =>
                                  _toggleActive(user, currentUserId),
                              onViewDetails: () =>
                                  _viewUserDetails(user, stats),
                              onCreateResetCode: () => _createResetCode(user),
                            );
                          },
                        ),
        ),
      ],
    );
  }

  Widget _buildFilters(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search users...',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    setState(() {
                      _searchQuery = value;
                      _applyFilters();
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Refresh users',
                onPressed: _refreshing ? null : _refreshFromCloud,
                icon: _refreshing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _departments.contains(_selectedDepartment)
                      ? _selectedDepartment
                      : 'All',
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Department',
                    border: OutlineInputBorder(),
                  ),
                  items: _departments
                      .map((dept) => DropdownMenuItem(
                            value: dept,
                            child: Text(dept, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _selectedDepartment = value;
                      _applyFilters();
                    });
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue:
                      _roles.contains(_selectedRole) ? _selectedRole : 'All',
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Role',
                    border: OutlineInputBorder(),
                  ),
                  items: _roles
                      .map((role) => DropdownMenuItem(
                            value: role,
                            child: Text(role, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _selectedRole = value;
                      _applyFilters();
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Checkbox(
                value: _showInactiveOnly,
                onChanged: (value) {
                  setState(() {
                    _showInactiveOnly = value ?? false;
                    _applyFilters();
                  });
                },
              ),
              const Expanded(child: Text('Show inactive users only')),
              Text('${_filteredUsers.length} users'),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndToggleRole(
    AppUser user,
    String? currentUserId,
  ) async {
    final isCurrentlyAdmin = user.role == 'admin';
    if (isCurrentlyAdmin && user.id == currentUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You cannot remove your own admin role.')),
      );
      return;
    }
    if (isCurrentlyAdmin &&
        (_totalAdminCount <= 1 || (user.isActive && _activeAdminCount <= 1))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot demote the last admin.')),
      );
      return;
    }

    final nextRole = isCurrentlyAdmin ? 'member' : 'admin';
    final name = _displayName(user);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Change User Role'),
        content: Text(
          isCurrentlyAdmin
              ? 'Demote $name from admin to member?'
              : 'Promote $name to admin?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    _creatingResetCode = true;
    try {
      final syncManager = context.read<DatabaseSyncManager>();
      await syncManager.updateUserRole(user.id, nextRole);
      await _loadUsers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$name is now $nextRole.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _friendlyUserError(e, 'Unable to update user role.'),
            ),
          ),
        );
      }
    }
  }

  Future<void> _toggleActive(AppUser user, String? currentUserId) async {
    if (user.isActive && user.id == currentUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('You cannot deactivate your own account.')),
      );
      return;
    }
    if (user.isActive && user.role == 'admin' && _activeAdminCount <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot deactivate the last admin.')),
      );
      return;
    }

    _creatingResetCode = true;
    try {
      final syncManager = context.read<DatabaseSyncManager>();
      final nextActive = !user.isActive;
      await syncManager.updateUserActive(user.id, nextActive);
      await _loadUsers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${_displayName(user)} ${nextActive ? 'activated' : 'deactivated'}.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _friendlyUserError(e, 'Unable to update user status.'),
            ),
          ),
        );
      }
    }
  }

  String _friendlyUserError(Object error, String fallback) {
    if (error is ApiException) {
      if (error.code == 'last_admin') {
        return 'Cannot change the last active admin.';
      }
      if (error.code == 'forbidden') {
        return 'You cannot perform this action on your own account.';
      }
      if (error.message.isNotEmpty) {
        return error.message;
      }
    }
    return fallback;
  }

  Future<void> _createResetCode(AppUser user) async {
    if (_creatingResetCode) return;
    final name = _displayName(user);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create reset code'),
        content: Text(
          'Create a one-time password reset code for $name? '
          'It expires in 30 minutes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    _creatingResetCode = true;
    try {
      final syncManager = context.read<DatabaseSyncManager>();
      final result = await syncManager.createPasswordResetCode(user.id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Password reset code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Share this code with $name. It is shown only once.'),
              const SizedBox(height: 12),
              SelectableText(
                result.code,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: result.code));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Reset code copied.')),
                  );
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _friendlyUserError(e, 'Unable to create reset code.'),
            ),
          ),
        );
      }
    } finally {
      _creatingResetCode = false;
    }
  }

  void _viewUserDetails(AppUser user, _UserBookingStats stats) {
    showDialog(
      context: context,
      builder: (context) => _UserDetailsDialog(
        user: user,
        displayName: _displayName(user),
        stats: stats,
      ),
    );
  }
}

class _UserBookingStats {
  const _UserBookingStats({this.totalBookings = 0, this.noShows = 0});

  final int totalBookings;
  final int noShows;
}

class _UserCard extends StatelessWidget {
  const _UserCard({
    required this.user,
    required this.displayName,
    required this.stats,
    required this.isSelf,
    required this.onToggleRole,
    required this.onToggleActive,
    required this.onViewDetails,
    required this.onCreateResetCode,
  });

  final AppUser user;
  final String displayName;
  final _UserBookingStats stats;
  final bool isSelf;
  final VoidCallback onToggleRole;
  final VoidCallback onToggleActive;
  final VoidCallback onViewDetails;
  final VoidCallback onCreateResetCode;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isRoleAdmin = user.role == 'admin';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: user.isActive
              ? colorScheme.primaryContainer
              : colorScheme.surfaceContainerHighest,
          child: Text(
            (displayName.isNotEmpty ? displayName[0] : '?').toUpperCase(),
            style: TextStyle(
              color: user.isActive
                  ? colorScheme.onPrimaryContainer
                  : colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        title: Text(displayName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(user.email),
            if (user.department != null && user.department!.isNotEmpty)
              Text('Department: ${user.department}'),
            Text(
              'Bookings: ${stats.totalBookings} • No-shows: ${stats.noShows}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Chip(
                  label: Text(user.role),
                  backgroundColor: isRoleAdmin
                      ? colorScheme.primaryContainer
                      : colorScheme.surfaceContainerHighest,
                  labelStyle: TextStyle(
                    color: isRoleAdmin
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
                if (!user.isActive)
                  Chip(
                    label: const Text('Inactive'),
                    backgroundColor: colorScheme.errorContainer,
                    labelStyle: TextStyle(color: colorScheme.onErrorContainer),
                  ),
              ],
            ),
          ],
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'User actions',
          onSelected: (value) {
            switch (value) {
              case 'role':
                onToggleRole();
                break;
              case 'active':
                onToggleActive();
                break;
              case 'details':
                onViewDetails();
                break;
              case 'reset_code':
                onCreateResetCode();
                break;
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'role',
              child: Row(
                children: [
                  Icon(isRoleAdmin
                      ? Icons.person_outline
                      : Icons.admin_panel_settings_outlined),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      isRoleAdmin ? 'Demote to Member' : 'Promote to Admin',
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'active',
              child: Row(
                children: [
                  Icon(user.isActive ? Icons.person_off : Icons.person),
                  const SizedBox(width: 8),
                  Text(user.isActive ? 'Deactivate' : 'Activate'),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'reset_code',
              child: Row(
                children: [
                  Icon(Icons.lock_reset),
                  SizedBox(width: 8),
                  Expanded(child: Text('Create reset code')),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'details',
              child: Row(
                children: [
                  Icon(Icons.info_outline),
                  SizedBox(width: 8),
                  Text('View Details'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UserDetailsDialog extends StatelessWidget {
  const _UserDetailsDialog({
    required this.user,
    required this.displayName,
    required this.stats,
  });

  final AppUser user;
  final String displayName;
  final _UserBookingStats stats;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(displayName),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DetailRow('Name', displayName),
          _DetailRow('Email', user.email),
          if (user.department != null)
            _DetailRow('Department', user.department!),
          _DetailRow('Role', user.role),
          _DetailRow('Active', user.isActive ? 'Yes' : 'No'),
          _DetailRow('Bookings', '${stats.totalBookings}'),
          _DetailRow('No-shows', '${stats.noShows}'),
          _DetailRow('Created', _formatDate(user.createdAt)),
          _DetailRow('Last Updated', _formatDate(user.updatedAt)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}';
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              '$label:',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}
