import 'package:material_ui/material_ui.dart';

abstract final class AppTheme {
  static final light = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF087E8B),
      surface: const Color(0xFFF7FAFC),
    ),
    useMaterial3: true,
    scaffoldBackgroundColor: const Color(0xFFF7FAFC),
    cardTheme: const CardThemeData(
      elevation: 0,
      color: Colors.white,
      margin: EdgeInsets.zero,
    ),
  );
}
