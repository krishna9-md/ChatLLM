import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:chat_llm/core/constants/constants.dart';
import 'package:chat_llm/core/security/storage_service.dart';
import 'package:chat_llm/features/chat/providers/chat_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Model Registry & Configured Models Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('getConfiguredModels returns empty list when nothing is saved (user-driven registry)', () async {
      final models = await SettingsService.getConfiguredModels();
      expect(models.isEmpty, isTrue);

      // When user sets a selected model in settings, fallback to that single model
      await SettingsService.setString(AppConstants.keySelectedModel, 'custom-llm-v1');
      final fallbackModels = await SettingsService.getConfiguredModels();
      expect(fallbackModels, ['custom-llm-v1']);
    });

    test('saveConfiguredModels stores custom models list and restores correctly', () async {
      final customList = [
        'gpt-4o',
        'claude-3-7-sonnet-20250219',
        'my-custom-fine-tuned-model:v2',
        'deepseek/deepseek-r1',
      ];

      await SettingsService.saveConfiguredModels(customList);
      final restored = await SettingsService.getConfiguredModels();

      expect(restored.length, customList.length);
      expect(restored, contains('my-custom-fine-tuned-model:v2'));
      expect(restored.first, 'gpt-4o');
    });

    test('ChatState holds activeModel and configuredModels', () {
      final state = ChatState(
        activeModel: 'claude-3-7-sonnet-20250219',
        configuredModels: ['gpt-4o', 'claude-3-7-sonnet-20250219'],
      );

      expect(state.activeModel, 'claude-3-7-sonnet-20250219');
      expect(state.configuredModels.length, 2);

      final updated = state.copyWith(
        activeModel: 'deepseek/deepseek-r1',
        configuredModels: [...state.configuredModels, 'deepseek/deepseek-r1'],
      );

      expect(updated.activeModel, 'deepseek/deepseek-r1');
      expect(updated.configuredModels.length, 3);
      expect(updated.configuredModels, contains('deepseek/deepseek-r1'));
    });

    test('Simulate /model command parsing and switching', () {
      String parseModelCommand(String input) {
        final text = input.trim();
        if (text == '/model') return '';
        if (text.startsWith('/model ')) {
          return text.substring(7).trim();
        }
        return '';
      }

      expect(parseModelCommand('/model'), '');
      expect(parseModelCommand('/model gpt-4o-mini'), 'gpt-4o-mini');
      expect(parseModelCommand('/model deepseek/deepseek-r1'), 'deepseek/deepseek-r1');
      expect(parseModelCommand('/model   claude-3-5-haiku  '), 'claude-3-5-haiku');
      expect(parseModelCommand('hello /model'), '');
    });
  });
}
