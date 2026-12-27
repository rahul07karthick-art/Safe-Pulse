import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import '../core/notifications/notification_service.dart';
import '../features/home/shared_home_screen.dart';

class SafePulseApp extends StatefulWidget {
  const SafePulseApp({required this.firebaseConfigured, super.key});

  final bool firebaseConfigured;

  @override
  State<SafePulseApp> createState() => _SafePulseAppState();
}

class _SafePulseAppState extends State<SafePulseApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  NotificationService? _notifications;

  @override
  void initState() {
    super.initState();
    if (widget.firebaseConfigured) {
      _notifications = NotificationService(navigatorKey: _navigatorKey);
      unawaited(_notifications!.start());
    }
  }

  @override
  void dispose() {
    final notifications = _notifications;
    if (notifications != null) unawaited(notifications.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'SafePulse',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: SharedHomeScreen(
        firebaseConfigured: widget.firebaseConfigured,
        showDemoNotificationTools: const bool.fromEnvironment('USE_FIREBASE_EMULATORS'),
        simulateNotification: _notifications?.simulateNotification,
      ),
    );
  }
}
