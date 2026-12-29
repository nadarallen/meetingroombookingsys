import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../features/auth/presentation/viewmodels/auth_view_model.dart';
import 'admin_analytics_page.dart';
import 'admin_bookings_tab.dart';
import 'admin_overview_tab.dart';
import 'admin_rooms_tab.dart';
import 'admin_settings_tab.dart';
import 'broadcast_notification_page.dart';
import 'user_management_page.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({
    super.key,
    this.initialTab = overviewTab,
    this.clock = DateTime.now,
  });

  static const int overviewTab = 0;
  static const int roomsTab = 1;
  static const int bookingsTab = 2;
  static const int usersTab = 3;
  static const int analyticsTab = 4;
  static const int settingsTab = 5;

  final int initialTab;
  final DateTime Function() clock;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  static const _tabLabels = [
    'Overview',
    'Rooms',
    'Bookings',
    'Users',
    'Analytics',
    'Settings',
  ];

  static const _tabIcons = [
    Icons.dashboard_outlined,
    Icons.meeting_room_outlined,
    Icons.event_note_outlined,
    Icons.people_outlined,
    Icons.analytics_outlined,
    Icons.settings_outlined,
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 5),
    );
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant AdminDashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      final target = widget.initialTab.clamp(0, 5);
      if (_tabController.index != target) {
        _tabController.index = target;
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  List<Widget> _buildChildren(BuildContext context) {
    return [
      AdminOverviewTab(
        clock: widget.clock,
        onViewAnalytics: () =>
            _tabController.animateTo(AdminDashboardPage.analyticsTab),
        onSendBroadcast: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const BroadcastNotificationPage(),
            ),
          );
        },
      ),
      const AdminRoomsTab(),
      const AdminBookingsTab(),
      const UserManagementPage(),
      const AdminAnalyticsPage(),
      const AdminSettingsTab(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final user = auth.user;
    final colorScheme = Theme.of(context).colorScheme;

    if (user == null || !user.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin Dashboard')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.admin_panel_settings,
                  size: 64,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Access Denied',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'You need admin privileges to access this page.',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final children = _buildChildren(context);

    if (width >= 840) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin Dashboard')),
        body: Row(
          children: [
            NavigationRail(
              extended: true,
              selectedIndex: _tabController.index,
              onDestinationSelected: (index) {
                _tabController.animateTo(index);
              },
              destinations: List.generate(
                _tabLabels.length,
                (i) => NavigationRailDestination(
                  icon: Icon(_tabIcons[i]),
                  label: Text(_tabLabels[i]),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: children[_tabController.index],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Dashboard'),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: _tabLabels.map((label) => Tab(text: label)).toList(),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: children,
      ),
    );
  }
}
