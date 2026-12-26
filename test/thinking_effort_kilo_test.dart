import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:chat_llm/core/constants/constants.dart';
import 'package:chat_llm/core/security/storage_service.dart';
import 'package:chat_llm/core/services/thinking_transform.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/providers/adapters/anthropic_adapter.dart';
import 'package:chat_llm/features/providers/adapters/base_llm_adapter.dart';
import 'package:chat_llm/features/providers/adapters/openai_adapter.dart';

Dio _mockSseDio(
  void Function(RequestOptions options) onCapture, {
  List<String>? sseLines,
}) {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) {
      onCapture(options);
      final controller = StreamController<Uint8List>();
      final lines = sseLines ?? ['data: [DONE]\n\n'];
      for (final line in lines) {
        controller.add(Uint8List.fromList(utf8.encode(line)));
      }
      controller.close();

      return handler.resolve(
        Response<ResponseBody>(
          requestOptions: options,
          statusCode: 200,
          data: ResponseBody(
            controller.stream,
            200,
            headers: {
              'content-type': ['text/event-stream'],
            },
          ),
        ),
      );
    },
  ));
  return dio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Kilo Thinking & Effort Architecture Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('Default mode is strict passthrough on OpenAICompatibleAdapter (no parameter override)', () async {
      final capturedBodies = <Map<String, dynamic>>[];
      final dio = _mockSseDio((opts) {
        capturedBodies.add(Map<String, dynamic>.from(opts.data as Map));
      });

      final adapter = OpenAICompatibleAdapter(
        apiKey: 'sk-test',
        baseUrl: 'https://router.example.com/v1',
        dio: dio,
      );

      final history = [
        ChatMessage(id: 'u1', sessionId: 's1', role: MessageRole.user, content: 'Hi'),
      ];

      for (final modelId in [
        'ag/gemini-4-hydrogen-xhigh',
        'ag/gemini-3.8-flash-high',
        'deepseek/deepseek-r1',
        'o3-mini',
      ]) {
        final stream = await adapter.sendMessageStream(
          history: history,
          systemPrompt: 'System',
          config: GenerationConfig(model: modelId), // default reasoningEffort == 'default'
          sessionId: 's1',
        );
        await stream.drain();
      }

      expect(capturedBodies.length, 4);
      for (final body in capturedBodies) {
        expect(body.containsKey('reasoning_effort'), isFalse);
        expect(body.containsKey('thinking'), isFalse);
        expect(body.containsKey('output_config'), isFalse);
        expect(body.containsKey('max_completion_tokens'), isFalse);
      }

      // Hardcoded Gemini / general models still keep temperature; o3/r1 omit temperature
      expect(capturedBodies[0]['temperature'], 0.7);
      expect(capturedBodies[1]['temperature'], 0.7);
      expect(capturedBodies[2].containsKey('temperature'), isFalse);
      expect(capturedBodies[3].containsKey('temperature'), isFalse);
    });

    test('Default mode still captures passive thinking traces from SSE stream', () async {
      final sseLines = [
        'data: ${jsonEncode({'choices': [{'delta': {'reasoning_content': 'Step 1. '}}]})}\n\n',
        'data: ${jsonEncode({'choices': [{'delta': {'reasoning_details': [{'type': 'reasoning.text', 'text': 'Step 2.'}]}}]})}\n\n',
        'data: ${jsonEncode({'choices': [{'delta': {'content': 'Final answer'}, 'finish_reason': 'stop'}]})}\n\n',
        'data: [DONE]\n\n',
      ];

      final dio = _mockSseDio((_) {}, sseLines: sseLines);
      final adapter = OpenAICompatibleAdapter(
        apiKey: 'sk-test',
        baseUrl: 'https://router.example.com/v1',
        dio: dio,
      );

      final stream = await adapter.sendMessageStream(
        history: [ChatMessage(id: 'u1', role: MessageRole.user, content: 'Test')],
        systemPrompt: '',
        config: const GenerationConfig(model: 'ag/gemini-4-hydrogen-xhigh'),
      );

      final thinkingBuf = StringBuffer();
      final textBuf = StringBuffer();
      await for (final chunk in stream) {
        if (chunk.thinkingDelta != null) thinkingBuf.write(chunk.thinkingDelta);
        if (chunk.textDelta != null) textBuf.write(chunk.textDelta);
      }

      expect(thinkingBuf.toString(), 'Step 1. Step 2.');
      expect(textBuf.toString(), 'Final answer');
    });

    test('OpenAICompatibleAdapter preserves xhigh without downgrading and supports Kilo adaptive wire format', () async {
      final capturedBodies = <Map<String, dynamic>>[];
      final dio = _mockSseDio((opts) {
        capturedBodies.add(Map<String, dynamic>.from(opts.data as Map));
      });
      final adapter = OpenAICompatibleAdapter(
        apiKey: 'sk-test',
        baseUrl: 'https://router.example.com/v1',
        dio: dio,
      );
      final history = [ChatMessage(id: 'u1', role: MessageRole.user, content: 'Solve')];

      // 1. Auto mode with xhigh -> reasoning_effort: 'xhigh'
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: '',
        config: const GenerationConfig(
          model: 'gpt-5.3-codex',
          reasoningEffort: 'xhigh',
          thinkingMode: 'auto',
        ),
      ))
          .drain();

      // 2. Adaptive mode with xhigh -> thinking: {type: adaptive}, output_config: {effort: xhigh}
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: '',
        config: const GenerationConfig(
          model: 'ag/gemini-pro-agent',
          reasoningEffort: 'xhigh',
          thinkingMode: 'adaptive',
        ),
      ))
          .drain();

      // 3. Effort 'adaptive' -> thinking: {type: adaptive} without output_config
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: '',
        config: const GenerationConfig(
          model: 'ag/claude-sonnet-4-6',
          reasoningEffort: 'adaptive',
          thinkingMode: 'adaptive',
        ),
      ))
          .drain();

      // 4. Effort 'none' -> reasoning_effort: 'none' and gpt-5 allows temperature
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: '',
        config: const GenerationConfig(
          model: 'gpt-5.2',
          reasoningEffort: 'none',
          thinkingMode: 'auto',
          temperature: 0.4,
        ),
      ))
          .drain();

      expect(capturedBodies[0]['reasoning_effort'], 'xhigh');
      expect(capturedBodies[0].containsKey('temperature'), isFalse);

      expect(capturedBodies[1]['thinking'], {'type': 'adaptive'});
      expect(capturedBodies[1]['output_config'], {'effort': 'xhigh'});

      expect(capturedBodies[2]['thinking'], {'type': 'adaptive'});
      expect(capturedBodies[2].containsKey('output_config'), isFalse);

      expect(capturedBodies[3]['reasoning_effort'], 'none');
      expect(capturedBodies[3]['temperature'], 0.4);
    });

    test('AnthropicAdapter honors default passthrough, adaptive + summarized display, and legacy budget_tokens', () async {
      final capturedBodies = <Map<String, dynamic>>[];
      final dio = _mockSseDio(
        (opts) => capturedBodies.add(Map<String, dynamic>.from(opts.data as Map)),
        sseLines: ['event: ping\ndata: {}\n\n'],
      );
      final adapter = AnthropicAdapter(apiKey: 'sk-ant', dio: dio);
      final history = [ChatMessage(id: 'u1', role: MessageRole.user, content: 'Hi')];

      // 1. Default passthrough -> no thinking, keeps temperature
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: 'Sys',
        config: const GenerationConfig(
          model: 'claude-sonnet-4-6',
          temperature: 0.35,
          reasoningEffort: 'default',
        ),
      ))
          .drain();

      // 2. Opus 4.7 with high -> adaptive + display: summarized + output_config.effort
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: 'Sys',
        config: const GenerationConfig(
          model: 'claude-opus-4-7',
          reasoningEffort: 'high',
          thinkingMode: 'auto',
        ),
      ))
          .drain();

      // 3. Claude 3.7 Sonnet with high -> legacy enabled + budget_tokens: 12000 + max_tokens bumped
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: 'Sys',
        config: const GenerationConfig(
          model: 'claude-3-7-sonnet-20250219',
          reasoningEffort: 'high',
          thinkingMode: 'auto',
          maxOutputTokens: 8192,
        ),
      ))
          .drain();

      // 4. Off ('none') -> thinking: {type: disabled}
      await (await adapter.sendMessageStream(
        history: history,
        systemPrompt: 'Sys',
        config: const GenerationConfig(
          model: 'claude-sonnet-4-6',
          reasoningEffort: 'none',
          temperature: 0.6,
        ),
      ))
          .drain();

      expect(capturedBodies[0].containsKey('thinking'), isFalse);
      expect(capturedBodies[0].containsKey('output_config'), isFalse);
      expect(capturedBodies[0]['temperature'], 0.35);

      expect(capturedBodies[1]['thinking'], {'type': 'adaptive', 'display': 'summarized'});
      expect(capturedBodies[1]['output_config'], {'effort': 'high'});
      expect(capturedBodies[1]['temperature'], 1.0);

      expect(capturedBodies[2]['thinking'], {'type': 'enabled', 'budget_tokens': 12000});
      expect(capturedBodies[2]['max_tokens'], 16096);
      expect(capturedBodies[2]['temperature'], 1.0);

      expect(capturedBodies[3]['thinking'], {'type': 'disabled'});
      expect(capturedBodies[3]['temperature'], 0.6);
    });

    test('Per-model effort memory isolates variants across models and defaults unknown models to passthrough', () async {
      await SettingsService.setEffortProfileForModel(
        'ag/claude-sonnet-4-6',
        const ModelEffortProfile(effort: 'high', thinkingMode: 'adaptive'),
      );
      await SettingsService.setEffortProfileForModel(
        'gpt-5.3-codex',
        const ModelEffortProfile(effort: 'xhigh', thinkingMode: 'auto'),
      );

      final claudeProfile = await SettingsService.getEffortProfileForModel('ag/claude-sonnet-4-6');
      final codexProfile = await SettingsService.getEffortProfileForModel('gpt-5.3-codex');
      final hardcodedGeminiProfile = await SettingsService.getEffortProfileForModel('ag/gemini-4-hydrogen-xhigh');

      expect(claudeProfile.effort, 'high');
      expect(claudeProfile.thinkingMode, 'adaptive');
      expect(codexProfile.effort, 'xhigh');
      expect(codexProfile.thinkingMode, 'auto');
      expect(hardcodedGeminiProfile.effort, 'default');
      expect(hardcodedGeminiProfile.thinkingMode, 'auto');
    });

    test('Legacy migration converts unconfigured extendedThinking=false to clean default passthrough', () async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyExtendedThinkingEnabled: false,
        AppConstants.keyReasoningEffort: 'medium',
        AppConstants.keyThinkingBudgetMode: 'adaptive',
        AppConstants.keySelectedModel: 'ag/gemini-4-hydrogen-xhigh',
      });

      final profile = await SettingsService.getEffortProfileForModel('ag/gemini-4-hydrogen-xhigh');
      expect(profile.effort, 'default');
      expect(await SettingsService.getBool(AppConstants.keyEffortArchMigrated), isTrue);
    });

    test('Legacy migration preserves explicitly enabled extendedThinking settings on active model', () async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyExtendedThinkingEnabled: true,
        AppConstants.keyReasoningEffort: 'xhigh',
        AppConstants.keyThinkingBudgetMode: 'manual',
        AppConstants.keyThinkingBudgetTokens: 16000,
        AppConstants.keySelectedModel: 'claude-3-7-sonnet-20250219',
      });

      final profile = await SettingsService.getEffortProfileForModel('claude-3-7-sonnet-20250219');
      expect(profile.effort, 'xhigh');
      expect(profile.thinkingMode, 'manual');
      expect(profile.budgetTokens, 16000);

      // Other models still start at clean passthrough default
      final other = await SettingsService.getEffortProfileForModel('ag/gemini-3.8-flash-high');
      expect(other.effort, 'default');
    });

    test('Research elevation never overrides default passthrough or hardcoded effort models', () {
      expect(ThinkingTransform.elevateForResearch('default', 'gpt-4o'), 'default');
      expect(ThinkingTransform.elevateForResearch('default', 'ag/gemini-4-hydrogen-xhigh'), 'default');
      expect(ThinkingTransform.elevateForResearch('low', 'ag/gemini-3.8-flash-high'), 'low');
      expect(ThinkingTransform.elevateForResearch('low', 'gpt-4o'), 'high');
      expect(ThinkingTransform.elevateForResearch('medium', 'claude-sonnet-4-6'), 'high');
      expect(ThinkingTransform.elevateForResearch('xhigh', 'gpt-5.3-codex'), 'xhigh');
    });
  });
}
