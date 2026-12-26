import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../constants/constants.dart';
import '../security/storage_service.dart';

class CliTheme {
  final String id;
  final String name;
  final String description;
  final Color background;
  final Color surface;
  final Color surfaceElevated;
  final Color border;
  final Color borderLight;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accentGreen;
  final Color accentAmber;
  final Color accentRed;
  final Color accentCyan;
  final Color accentPurple;

  const CliTheme({
    required this.id,
    required this.name,
    required this.description,
    required this.background,
    required this.surface,
    required this.surfaceElevated,
    required this.border,
    required this.borderLight,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accentGreen,
    required this.accentAmber,
    required this.accentRed,
    required this.accentCyan,
    required this.accentPurple,
  });

  static CliTheme current = defaultTheme;

  // --- 1. Default (Flat Charcoal CLI - Aider / Claude Code style) ---
  static const CliTheme defaultTheme = CliTheme(
    id: 'default',
    name: 'Default Flat',
    description: 'Flat charcoal terminal dark with clean emerald accents',
    background: Color(0xFF0F1117),
    surface: Color(0xFF161922),
    surfaceElevated: Color(0xFF1E2230),
    border: Color(0xFF262C3D),
    borderLight: Color(0xFF384055),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFF94A3B8),
    textMuted: Color(0xFF64748B),
    accentGreen: Color(0xFF22C55E),
    accentAmber: Color(0xFFF59E0B),
    accentRed: Color(0xFFEF4444),
    accentCyan: Color(0xFF38BDF8),
    accentPurple: Color(0xFF818CF8),
  );

  // --- 2. Dracula (Refined Deep Vampire Dark) ---
  static const CliTheme draculaTheme = CliTheme(
    id: 'dracula',
    name: 'Dracula',
    description: 'Deep gothic vampire night with neon green, purple & pink accents',
    background: Color(0xFF12121A),
    surface: Color(0xFF191A24),
    surfaceElevated: Color(0xFF222433),
    border: Color(0xFF2E3144),
    borderLight: Color(0xFF424761),
    textPrimary: Color(0xFFF8F8F2),
    textSecondary: Color(0xFFA0A5BA),
    textMuted: Color(0xFF6272A4),
    accentGreen: Color(0xFF50FA7B),
    accentAmber: Color(0xFFF1FA8C),
    accentRed: Color(0xFFFF5555),
    accentCyan: Color(0xFF8BE9FD),
    accentPurple: Color(0xFFBD93F9),
  );

  // --- 3. Nord (Refined Deep Arctic Polar Dark) ---
  static const CliTheme nordTheme = CliTheme(
    id: 'nord',
    name: 'Nord',
    description: 'Deep arctic night with frost cyan, aurora green & cold slate',
    background: Color(0xFF0F141C),
    surface: Color(0xFF161D27),
    surfaceElevated: Color(0xFF1F2734),
    border: Color(0xFF283344),
    borderLight: Color(0xFF3B485E),
    textPrimary: Color(0xFFECEFF4),
    textSecondary: Color(0xFF94A1B5),
    textMuted: Color(0xFF5F6D82),
    accentGreen: Color(0xFFA3BE8C),
    accentAmber: Color(0xFFEBCB8B),
    accentRed: Color(0xFFBF616A),
    accentCyan: Color(0xFF88C0D0),
    accentPurple: Color(0xFFB48EAD),
  );

  // --- 4. Monokai (Refined Warm Hacker Dark) ---
  static const CliTheme monokaiTheme = CliTheme(
    id: 'monokai',
    name: 'Monokai',
    description: 'Deep warm charcoal terminal with vivid lime, yellow & magenta',
    background: Color(0xFF131411),
    surface: Color(0xFF1A1C17),
    surfaceElevated: Color(0xFF242620),
    border: Color(0xFF33352C),
    borderLight: Color(0xFF484B3E),
    textPrimary: Color(0xFFF8F8F2),
    textSecondary: Color(0xFFA8A79B),
    textMuted: Color(0xFF6E6D60),
    accentGreen: Color(0xFFA6E22E),
    accentAmber: Color(0xFFE6DB74),
    accentRed: Color(0xFFF92672),
    accentCyan: Color(0xFF66D9EF),
    accentPurple: Color(0xFFAE81FF),
  );

  // --- 5. Solarized Dark (Refined Deep Precision Teal) ---
  static const CliTheme solarizedTheme = CliTheme(
    id: 'solarized',
    name: 'Solarized Dark',
    description: 'Deep precision teal-void dark palette designed for terminal endurance',
    background: Color(0xFF021319),
    surface: Color(0xFF071C23),
    surfaceElevated: Color(0xFF0E2730),
    border: Color(0xFF183B45),
    borderLight: Color(0xFF24515E),
    textPrimary: Color(0xFFEEE8D5),
    textSecondary: Color(0xFF93A1A1),
    textMuted: Color(0xFF586E75),
    accentGreen: Color(0xFF859900),
    accentAmber: Color(0xFFB58900),
    accentRed: Color(0xFFDC322F),
    accentCyan: Color(0xFF2AA198),
    accentPurple: Color(0xFF268BD2),
  );

  // --- 6. Cyber Neon (Refined Electric Void Dark) ---
  static const CliTheme neonTheme = CliTheme(
    id: 'neon',
    name: 'Cyber Neon',
    description: 'Pitch black cyber void with high-voltage neon green, cyan & pink',
    background: Color(0xFF06070B),
    surface: Color(0xFF0D0F17),
    surfaceElevated: Color(0xFF151825),
    border: Color(0xFF20253B),
    borderLight: Color(0xFF333A5C),
    textPrimary: Color(0xFFF8FAFC),
    textSecondary: Color(0xFF939BB5),
    textMuted: Color(0xFF58607A),
    accentGreen: Color(0xFF00FF66),
    accentAmber: Color(0xFFFFE600),
    accentRed: Color(0xFFFF0055),
    accentCyan: Color(0xFF00F0FF),
    accentPurple: Color(0xFFFF007F),
  );

  // --- 7. Gruvbox (Refined Vintage Warm Dark) ---
  static const CliTheme gruvboxTheme = CliTheme(
    id: 'gruvbox',
    name: 'Gruvbox',
    description: 'Deep warm vintage terminal with retro greens, yellow & orange',
    background: Color(0xFF121110),
    surface: Color(0xFF191816),
    surfaceElevated: Color(0xFF23211E),
    border: Color(0xFF322E29),
    borderLight: Color(0xFF4A443C),
    textPrimary: Color(0xFFEBDBB2),
    textSecondary: Color(0xFFA19482),
    textMuted: Color(0xFF6E6457),
    accentGreen: Color(0xFFB8BB26),
    accentAmber: Color(0xFFFABD2F),
    accentRed: Color(0xFFFB4934),
    accentCyan: Color(0xFF8EC07C),
    accentPurple: Color(0xFFD3869B),
  );

  // --- 8. Catppuccin (Refined Mocha Crust Dark) ---
  static const CliTheme catppuccinTheme = CliTheme(
    id: 'catppuccin',
    name: 'Catppuccin',
    description: 'Deep mocha crust palette with soothing pastel green, sky & lavender',
    background: Color(0xFF101016),
    surface: Color(0xFF161620),
    surfaceElevated: Color(0xFF1F1F2C),
    border: Color(0xFF2B2B3D),
    borderLight: Color(0xFF3E3E57),
    textPrimary: Color(0xFFCDD6F4),
    textSecondary: Color(0xFF9BA2BA),
    textMuted: Color(0xFF62667A),
    accentGreen: Color(0xFFA6E3A1),
    accentAmber: Color(0xFFF9E2AF),
    accentRed: Color(0xFFF38BA8),
    accentCyan: Color(0xFF89DCEB),
    accentPurple: Color(0xFFCBA6F7),
  );

  static const List<CliTheme> allThemes = [
    defaultTheme,
    draculaTheme,
    nordTheme,
    monokaiTheme,
    solarizedTheme,
    neonTheme,
    gruvboxTheme,
    catppuccinTheme,
  ];

  static CliTheme getById(String id) {
    final lower = id.toLowerCase().trim();
    return allThemes.firstWhere(
      (t) => t.id == lower,
      orElse: () => defaultTheme,
    );
  }

  ThemeData toThemeData() {
    return ThemeData(
      colorScheme: ColorScheme.dark(
        primary: accentGreen,
        surface: surface,
        onSurface: textPrimary,
      ),
      useMaterial3: true,
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accentGreen,
        selectionColor: accentGreen.withValues(alpha: 0.25),
        selectionHandleColor: accentGreen,
      ),
      dividerColor: border,
    );
  }
}

class CliColors {
  static CliTheme get current => CliTheme.current;

  static Color get background => current.background;
  static Color get surface => current.surface;
  static Color get surfaceElevated => current.surfaceElevated;
  static Color get border => current.border;
  static Color get borderLight => current.borderLight;
  static Color get textPrimary => current.textPrimary;
  static Color get textSecondary => current.textSecondary;
  static Color get textMuted => current.textMuted;
  static Color get accentGreen => current.accentGreen;
  static Color get accentAmber => current.accentAmber;
  static Color get accentRed => current.accentRed;
  static Color get accentCyan => current.accentCyan;
  static Color get accentPurple => current.accentPurple;
}

class CliThemeNotifier extends StateNotifier<CliTheme> {
  CliThemeNotifier() : super(CliTheme.defaultTheme) {
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final savedId = await SettingsService.getString(AppConstants.keyAppTheme);
    if (savedId != null && savedId.isNotEmpty) {
      final theme = CliTheme.getById(savedId);
      CliTheme.current = theme;
      state = theme;
    }
  }

  Future<void> setTheme(String themeId) async {
    final theme = CliTheme.getById(themeId);
    await SettingsService.setString(AppConstants.keyAppTheme, theme.id);
    CliTheme.current = theme;
    state = theme;
  }
}

final cliThemeProvider = StateNotifierProvider<CliThemeNotifier, CliTheme>((ref) {
  return CliThemeNotifier();
});
