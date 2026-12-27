import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../features/auth/presentation/pages/login_page.dart';
import '../../features/auth/presentation/pages/profile_page.dart';
import '../../features/auth/presentation/pages/register_page.dart';
import '../../features/auth/presentation/viewmodels/auth_view_model.dart';
import '../../features/bookings/presentation/pages/booking_list_page.dart';
import '../../features/bookings/presentation/pages/new_booking_page.dart';
import '../../features/bookings/presentation/viewmodels/booking_view_model.dart';
import '../../features/home/presentation/pages/home_page.dart';
import '../../features/rooms/presentation/pages/room_detail_page.dart';
import '../../features/rooms/presentation/pages/room_list_page.dart';
import '../../features/rooms/presentation/pages/room_map_page.dart';
import '../../features/chat/presentation/pages/chat_page.dart';
import '../../features/splash/splash_page.dart';
import '../../features/admin/presentation/pages/admin_dashboard_page.dart';
import '../../shared/widgets/app_shell.dart';
import '../database/database_sync_manager.dart';
import '../database/local_database.dart';
import '../utils/site_time.dart';

class AppRouter {
  AppRouter(this._authViewModel);

  final AuthViewModel _authViewModel;

  static final _rootNavigatorKey = GlobalKey<NavigatorState>();

  late final GoRouter router = GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: '/splash',
    refreshListenable: _authViewModel,
    redirect: (context, state) {
      final location = state.matchedLocation;
      final initialized = _authViewModel.isInitialized;
      final signedIn = _authViewModel.isAuthenticated;
      final isAuthRoute =
          location == '/auth/login' || location == '/auth/register';

      if (!initialized) {
        return location == '/splash' ? null : '/splash';
      }

      if (!signedIn && !isAuthRoute) {
        return '/auth/login';
      }

      if (signedIn && (isAuthRoute || location == '/splash')) {
        return '/';
      }

      final isAdminRoute = location == '/admin' ||
          location.startsWith('/admin/') ||
          state.uri.path == '/admin' ||
          state.uri.path.startsWith('/admin/');
      if (signedIn && !_authViewModel.isAdmin && isAdminRoute) {
        return '/';
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashPage(),
      ),
      GoRoute(
        path: '/auth/login',
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: '/auth/register',
        builder: (context, state) => const RegisterPage(),
      ),
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const HomePage(),
            routes: [
              GoRoute(
                path: 'rooms',
                builder: (context, state) => const RoomListPage(),
                routes: [
                  GoRoute(
                    path: 'map',
                    parentNavigatorKey: _rootNavigatorKey,
                    builder: (context, state) => const RoomMapPage(),
                  ),
                  GoRoute(
                    path: ':roomId',
                    parentNavigatorKey: _rootNavigatorKey,
                    builder: (context, state) => RoomDetailPage(
                      roomId: state.pathParameters['roomId']!,
                    ),
                  ),
                ],
              ),
              GoRoute(
                path: 'bookings',
                builder: (context, state) {
                  final filter = state.uri.queryParameters['filter'];
                  return BookingListPage(
                    key: ValueKey(filter),
                    filter: filter,
                  );
                },
                routes: [
                  GoRoute(
                    path: 'new',
                    parentNavigatorKey: _rootNavigatorKey,
                    builder: (context, state) {
                      final extra = state.extra;
                      final roomId = state.uri.queryParameters['roomId'];
                      final startParam = state.uri.queryParameters['start'];
                      final parsedStart =
                          startParam == null || startParam.isEmpty
                              ? null
                              : DateTime.tryParse(startParam);
                      final initialStart = parsedStart == null
                          ? null
                          : fromSiteWallTime(
                              parsedStart,
                              context.read<DatabaseSyncManager>().appSettings,
                            );
                      if (extra is BookingViewModel) {
                        return ChangeNotifierProvider<BookingViewModel>.value(
                          value: extra,
                          child: NewBookingPage(
                            initialRoomId: roomId,
                            initialStart: initialStart,
                          ),
                        );
                      }
                      return ChangeNotifierProvider<BookingViewModel>(
                        create: (context) => BookingViewModel(
                          syncManager: context.read<DatabaseSyncManager>(),
                          localDatabase: context.read<LocalDatabase>(),
                          currentUserId: () =>
                              context.read<AuthViewModel>().user?.uid,
                        )..load(),
                        child: NewBookingPage(
                          initialRoomId: roomId,
                          initialStart: initialStart,
                        ),
                      );
                    },
                  ),
                ],
              ),
              GoRoute(
                path: 'profile',
                parentNavigatorKey: _rootNavigatorKey,
                builder: (context, state) => const ProfilePage(),
              ),
              GoRoute(
                path: 'chat',
                parentNavigatorKey: _rootNavigatorKey,
                builder: (context, state) => const ChatPage(),
              ),
              GoRoute(
                path: 'admin',
                builder: (context, state) => const AdminDashboardPage(),
                routes: [
                  GoRoute(
                    path: 'users',
                    builder: (context, state) => const AdminDashboardPage(
                      initialTab: AdminDashboardPage.usersTab,
                    ),
                  ),
                  GoRoute(
                    path: 'analytics',
                    builder: (context, state) => const AdminDashboardPage(
                      initialTab: AdminDashboardPage.analyticsTab,
                    ),
                  ),
                  GoRoute(
                    path: 'settings',
                    builder: (context, state) => const AdminDashboardPage(
                      initialTab: AdminDashboardPage.settingsTab,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
