import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/safepulse_app.dart';
import 'core/firebase/firebase_bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final firebaseConfigured = await FirebaseBootstrap.initialize();

  runApp(
    ProviderScope(child: SafePulseApp(firebaseConfigured: firebaseConfigured)),
  );
}
