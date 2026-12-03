import 'package:material_ui/material_ui.dart';

/// "Royal maroon & gold" palette (approved mockup, 2026-12-03).
abstract final class Royal {
  static const velvet = Color(0xFF5A0F1E); // table
  static const velvetDark = Color(0xFF3A0812); // bars
  static const velvetMid = Color(0xFF4A0C18);
  static const gold = Color(0xFFE9C46A); // highlights, primary buttons
  static const trim = Color(0xFFB8893A); // borders
  static const cream = Color(0xFFF6E7C8); // secondary buttons
  static const textMuted = Color(0xFFE2C9A0);
  static const textSoft = Color(0xFFF0DDB8);
  static const ivory = Color(0xFFFFF8E7); // card faces
  static const cardRed = Color(0xFFC62828);
  static const cardBlack = Color(0xFF1B1B1B);
  static const plum = Color(0xFF2A1430); // Joker tile
  static const brown = Color(0xFF3A2410); // 7th-card tile
  static const cardBorder = Color(0xFFCDBF9F); // card-face edge
  static const goldGlow = Color(0x99E9C46A); // glow around highlights
  static const goldGlowStrong = Color(0xAAE9C46A); // seat on turn
  static const goldLine = Color(0x59E9C46A); // faint gold box edge
  static const goldLineStrong = Color(0x80E9C46A); // gold box edge
  static const creamFaint = Color(0x33F6E7C8); // disabled cream button
  static const inkSoft = Color(0xFF6B4A2A); // secondary text on ivory
  static const feltShade = Color(0x40000000); // info boxes on the felt
  static const feltLight = Color(0xFF6E1626); // centre of the felt

  /// Titles use the device's serif face (works offline; no font download).
  static const titleFamily = 'serif';

  static TextStyle title(double size) => TextStyle(
    fontFamily: titleFamily,
    fontWeight: FontWeight.w800,
    fontSize: size,
    color: gold,
  );

  static ThemeData theme() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: velvet,
          brightness: Brightness.dark,
        ).copyWith(
          primary: gold,
          onPrimary: velvetDark,
          secondary: cream,
          onSecondary: velvetMid,
          surface: velvetDark,
          onSurface: Colors.white,
        );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: velvet,
      appBarTheme: const AppBarTheme(
        backgroundColor: velvetDark,
        foregroundColor: gold,
        titleTextStyle: TextStyle(
          fontFamily: titleFamily,
          fontWeight: FontWeight.w800,
          fontSize: 20,
          color: gold,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: gold,
          foregroundColor: velvetDark,
          minimumSize: const Size(48, 48),
          textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          side: const BorderSide(color: trim, width: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: gold,
          minimumSize: const Size(64, 48),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: velvetDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: trim, width: 2),
        ),
        titleTextStyle: const TextStyle(
          fontFamily: titleFamily,
          fontWeight: FontWeight.w800,
          fontSize: 22,
          color: gold,
        ),
      ),
    );
  }
}

/// Gold-trimmed bar used at the top/bottom of the table.
BoxDecoration royalBar({bool top = true}) => BoxDecoration(
  color: Royal.velvetDark,
  border: top
      ? const Border(bottom: BorderSide(color: Royal.trim, width: 2))
      : const Border(top: BorderSide(color: Royal.trim, width: 2)),
);
