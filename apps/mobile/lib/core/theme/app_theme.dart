import 'package:material_ui/material_ui.dart';

/// Field-use theme: Material 3, high-contrast seed, and 48 dp minimum touch
/// targets on every button (reps use the app one-handed, often outdoors).
ThemeData buildAppTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF1F5FBF),
    brightness: brightness,
  );
  const minTarget = Size(48, 48);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: minTarget),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: minTarget),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: minTarget),
    ),
    cardTheme: const CardThemeData(margin: EdgeInsets.zero),
  );
}
