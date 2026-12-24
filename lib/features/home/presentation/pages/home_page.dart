import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/theme/theme_notifier.dart';
import '../../../../core/utils/formatters.dart';
import '../../../auth/presentation/viewmodels/auth_view_model.dart';
import '../../../ml/services/recommendation_service.dart';

enum _HomeMenu { profile, logout }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final user = auth.user;

    return Scaffold(
      appBar: AppBar(
        title: Text(
            user != null ? 'Welcome, ${user.fullName}' : AppStrings.appName),
        actions: [
          IconButton(
            tooltip: 'Toggle theme',
            onPressed: () => context.read<ThemeNotifier>().toggle(),
            icon: const Icon(Icons.brightness_6_outlined),
          ),
          PopupMenuButton<_HomeMenu>(
            tooltip: 'Account menu',
            onSelected: (value) => _handleMenu(context, value),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _HomeMenu.profile,
                child: Text('Profile'),
              ),
              PopupMenuItem(
                value: _HomeMenu.logout,
                child: Text('Sign out'),
              ),
            ],
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              ElevatedButton.icon(
                onPressed: () => context.go('/bookings/new'),
                icon: const Icon(Icons.add),
                label: const Text('New booking'),
              ),
              const SizedBox(height: AppSpacing.lg),
              _action(Icons.meeting_room_outlined, AppStrings.rooms,
                  'Find a room and book it', '/rooms'),
              _action(Icons.event_note_outlined, 'My bookings',
                  'Upcoming meetings and history', '/bookings'),
              _action(Icons.map_outlined, 'Rooms Map',
                  'See which rooms are free now', '/rooms/map'),
              _action(Icons.chat_bubble_outline, 'AI Concierge',
                  'Ask about rooms, bookings and policies', '/chat'),
              _action(Icons.person_outline, 'Profile',
                  'Review and edit your information', '/profile'),
              if (user?.isAdmin == true) ...[
                const SizedBox(height: AppSpacing.lg),
                Semantics(
                  header: true,
                  child: Text('Admin panel',
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                const SizedBox(height: AppSpacing.sm),
                _action(Icons.dashboard, 'Dashboard',
                    'System overview and bookings', '/admin'),
                _action(Icons.people, 'User Management',
                    'Manage users and permissions', '/admin/users'),
                _action(Icons.analytics, 'Analytics',
                    'Usage statistics and reports', '/admin/analytics'),
                _action(Icons.settings, 'System Settings',
                    'Booking rules and app settings', '/admin/settings'),
              ],
              if (user != null) ...[
                const SizedBox(height: AppSpacing.lg),
                _RecommendedRoomsSection(userId: user.uid),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(IconData icon, String title, String subtitle, String path) {
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title),
        subtitle: Text(
          subtitle,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.go(path),
      ),
    );
  }

  Future<void> _handleMenu(BuildContext context, _HomeMenu selection) async {
    switch (selection) {
      case _HomeMenu.profile:
        if (context.mounted) context.go('/profile');
        break;
      case _HomeMenu.logout:
        final auth = context.read<AuthViewModel>();
        await auth.logout();
        if (!context.mounted) return;
        final message = auth.errorMessage ?? auth.infoMessage;
        if (message != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(message)));
          auth.clearMessages();
        }
        break;
    }
  }
}

/// Widget that displays recommended rooms based on ML analysis
class _RecommendedRoomsSection extends StatefulWidget {
  const _RecommendedRoomsSection({required this.userId});

  final String userId;

  @override
  State<_RecommendedRoomsSection> createState() =>
      _RecommendedRoomsSectionState();
}

class _RecommendedRoomsSectionState extends State<_RecommendedRoomsSection> {
  bool _loading = false;
  List<RoomScore> _recommendations = [];

  @override
  void initState() {
    super.initState();
    _loadRecommendations();
  }

  Future<void> _loadRecommendations() async {
    _loading = true;
    try {
      final localDatabase = context.read<LocalDatabase>();
      final service = RecommendationService(localDatabase: localDatabase);
      final recommendations = await service.getRecommendedRooms(widget.userId);

      if (mounted) {
        setState(() {
          _recommendations = recommendations;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (_recommendations.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child:
              Text('Recommended for you', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: AppSpacing.sm),
        for (final recommendation in _recommendations)
          Card(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(Icons.lightbulb_outline,
                  color: theme.colorScheme.primary),
              title: Text(recommendation.room.name),
              subtitle: Text(
                [
                  if (recommendation.reasons.isNotEmpty)
                    recommendation.reasons.first,
                  formatPeople(recommendation.room.capacity),
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go(Uri(
                path: '/bookings/new',
                queryParameters: {'roomId': recommendation.room.id},
              ).toString()),
            ),
          ),
      ],
    );
  }
}
