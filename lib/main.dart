import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/config/api_config.dart';
import 'core/database/database_sync_manager.dart';
import 'core/network/remote_api.dart';
import 'core/database/local_database.dart';
import 'core/database/sync_coordinator.dart';
import 'core/network/api_client.dart';
import 'core/network/session_store.dart';
import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_notifier.dart';
import 'features/auth/data/repositories/auth_repository_impl.dart';
import 'features/auth/presentation/viewmodels/auth_view_model.dart';
import 'shared/services/notification_service.dart';
import 'shared/services/ai/ai_chat_service.dart';
import 'shared/services/storage_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!ApiConfig.isValid) {
    runApp(const _MissingServerAddressApp());
    return;
  }

  await Firebase.initializeApp();
  await NotificationService.instance.initialize();
  final prefs = await SharedPreferences.getInstance();

  final sessionStore = SharedPreferencesSessionStore(prefs);
  final apiClient = ApiClient(
    baseUrl: ApiConfig.baseUrl,
    httpClient: http.Client(),
    sessionStore: sessionStore,
  );
  final authRepository = AuthRepositoryImpl(apiClient, sessionStore);
  final localDatabase = LocalDatabase.instance;
  final remoteApi = RemoteApi(apiClient);
  final storageService = StorageService();
  final aiChatService = AiChatService();
  late final AuthViewModel authViewModel;
  final syncManager = DatabaseSyncManager(
    localDatabase: localDatabase,
    remoteApi: remoteApi,
    isAdmin: () => authViewModel.isAdmin,
  );
  late final SyncCoordinator syncCoordinator;
  authViewModel = AuthViewModel(
    authRepository,
    prefs,
    onLogout: () => syncCoordinator.handleLogout(),
  );
  syncCoordinator = SyncCoordinator(
    syncManager: syncManager,
    authViewModel: authViewModel,
  );
  await authViewModel.init();
  syncCoordinator.start();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeNotifier(prefs)..load()),
        ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
        Provider<DatabaseSyncManager>.value(value: syncManager),
        ChangeNotifierProvider<SyncCoordinator>.value(value: syncCoordinator),
        Provider<LocalDatabase>.value(value: localDatabase),
        Provider<RemoteApi>.value(value: remoteApi),
        Provider<StorageService>.value(value: storageService),
        Provider<AiChatService>.value(value: aiChatService),
      ],
      child: const MeetingRoomApp(),
    ),
  );
}

class MeetingRoomApp extends StatefulWidget {
  const MeetingRoomApp({super.key});

  @override
  State<MeetingRoomApp> createState() => _MeetingRoomAppState();
}

class _MeetingRoomAppState extends State<MeetingRoomApp> {
  GoRouter? _router;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _router ??= AppRouter(context.read<AuthViewModel>()).router;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeNotifier>();
    final router = _router;

    return MaterialApp.router(
      title: 'Meeting Room Booking',
      debugShowCheckedModeBanner: false,
      themeMode: theme.themeMode,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      routerConfig: router,
    );
  }
}

class _MissingServerAddressApp extends StatelessWidget {
  const _MissingServerAddressApp();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'This build has no server address',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
