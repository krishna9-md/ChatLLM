import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:chat_llm/core/constants/constants.dart';
import 'package:chat_llm/core/security/storage_service.dart';
import 'package:chat_llm/core/theme/cli_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CLI Themes & Palette System Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('allThemes contains all 8 authentic developer CLI themes', () {
      final themeIds = CliTheme.allThemes.map((t) => t.id).toList();
      expect(themeIds, contains('default'));
      expect(themeIds, contains('dracula'));
      expect(themeIds, contains('nord'));
      expect(themeIds, contains('monokai'));
      expect(themeIds, contains('solarized'));
      expect(themeIds, contains('neon'));
      expect(themeIds, contains('gruvbox'));
      expect(themeIds, contains('catppuccin'));
      expect(CliTheme.allThemes.length, 8);
    });

    test('getById retrieves correct theme case-insensitively with default fallback', () {
      expect(CliTheme.getById('dracula').id, equals('dracula'));
      expect(CliTheme.getById('DRACULA').id, equals('dracula'));
      expect(CliTheme.getById('Nord').id, equals('nord'));
      expect(CliTheme.getById('Monokai').id, equals('monokai'));
      expect(CliTheme.getById('Solarized').id, equals('solarized'));
      expect(CliTheme.getById('NEON').id, equals('neon'));
      expect(CliTheme.getById('non_existent_theme').id, equals('default'));
    });

    test('each theme generates a complete, valid ThemeData', () {
      for (final theme in CliTheme.allThemes) {
        final themeData = theme.toThemeData();
        expect(themeData.scaffoldBackgroundColor, equals(theme.background));
        expect(themeData.colorScheme.primary, equals(theme.accentGreen));
        expect(themeData.colorScheme.surface, equals(theme.surface));
        expect(themeData.dividerColor, equals(theme.border));
      }
    });

    test('all themes maintain dark canvas and surface elevation consistency (no inverted or washed-out blocks)', () {
      for (final theme in CliTheme.allThemes) {
        // Background should be deep dark (per-component RGB <= 0x1A)
        expect(theme.background.r <= 0.12, isTrue,
            reason: '${theme.name} background is too bright for a dark terminal canvas');

        // Surface must be equal to or lighter than background (never darker/inverted)
        expect(theme.surface.computeLuminance() >= theme.background.computeLuminance(), isTrue,
            reason: '${theme.name} surface is inverted (darker than background)');

        // SurfaceElevated must be lighter than surface
        expect(theme.surfaceElevated.computeLuminance() >= theme.surface.computeLuminance(), isTrue,
            reason: '${theme.name} surfaceElevated must be elevated above surface');

        // Text primary must be high contrast light
        expect(theme.textPrimary.computeLuminance() > 0.65, isTrue,
            reason: '${theme.name} textPrimary has insufficient contrast');
      }
    });

    test('theme persistence in SettingsService works correctly', () async {
      await SettingsService.setString(AppConstants.keyAppTheme, 'dracula');
      final savedId = await SettingsService.getString(AppConstants.keyAppTheme);
      expect(savedId, equals('dracula'));

      final restoredTheme = CliTheme.getById(savedId!);
      expect(restoredTheme.name, equals('Dracula'));
      expect(restoredTheme.accentGreen, equals(const Color(0xFF50FA7B)));
    });

    test('parse /theme command variations', () {
      String parseThemeCommand(String input) {
        final text = input.trim();
        if (text == '/theme') return '';
        if (text.startsWith('/theme ')) {
          return text.substring(7).trim();
        }
        return '';
      }

      expect(parseThemeCommand('/theme'), '');
      expect(parseThemeCommand('/theme dracula'), 'dracula');
      expect(parseThemeCommand('/theme nord'), 'nord');
      expect(parseThemeCommand('/theme   neon  '), 'neon');
      expect(parseThemeCommand('/theme monokai'), 'monokai');
      expect(parseThemeCommand('hello /theme'), '');
    });
  });
}
