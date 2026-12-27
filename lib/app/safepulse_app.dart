import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import '../features/home/shared_home_screen.dart';

class SafePulseApp extends StatelessWidget {
  const SafePulseApp({required this.firebaseConfigured, super.key});

  final bool firebaseConfigured;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SafePulse',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: SharedHomeScreen(firebaseConfigured: firebaseConfigured),
    );
  }
}
