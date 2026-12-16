import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/theme/app_theme.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:meeting_room_booking/shared/services/ai/ai_chat_service.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_auth_repository.dart';

/// Pumps [child] wrapped in [MultiProvider] and optionally a [MaterialApp].
Future<void> pumpWithProviders(
  WidgetTester tester,
  Widget child, {
  AuthViewModel? authViewModel,
  ThemeNotifier? themeNotifier,
  DatabaseSyncManager? syncManager,
  LocalDatabase? localDatabase,
  FirestoreService? firestoreService,
  AiChatService? aiChatService,
  List<SingleChildWidget> extraProviders = const [],
  bool wrapWithMaterialApp = true,
}) async {
  SharedPreferences? prefs;
  if (authViewModel == null || themeNotifier == null) {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  }

  final resolvedTheme = themeNotifier ?? (ThemeNotifier(prefs!)..load());
  final resolvedAuth =
      authViewModel ?? (AuthViewModel(FakeAuthRepository(), prefs!)..init());

  final providers = <SingleChildWidget>[
    ChangeNotifierProvider<ThemeNotifier>.value(value: resolvedTheme),
    ChangeNotifierProvider<AuthViewModel>.value(value: resolvedAuth),
    if (syncManager != null)
      Provider<DatabaseSyncManager>.value(value: syncManager),
    if (localDatabase != null)
      Provider<LocalDatabase>.value(value: localDatabase),
    if (firestoreService != null)
      Provider<FirestoreService>.value(value: firestoreService),
    if (aiChatService != null)
      Provider<AiChatService>.value(value: aiChatService),
    ...extraProviders,
  ];

  final widget = wrapWithMaterialApp
      ? MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: resolvedTheme.themeMode,
          home: child,
        )
      : child;

  await tester.pumpWidget(
    MultiProvider(
      providers: providers,
      child: widget,
    ),
  );
}
