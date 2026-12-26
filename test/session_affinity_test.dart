import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/providers/adapters/base_llm_adapter.dart';
import 'package:chat_llm/features/providers/adapters/openai_adapter.dart';
import 'package:chat_llm/features/providers/adapters/anthropic_adapter.dart';

void main() {
  group('Session Affinity & Prompt Caching Header Tests', () {
    test('OpenAICompatibleAdapter injects session affinity headers and body parameters', () async {
      RequestOptions? capturedOptions;

      final testDio = Dio();
      testDio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedOptions = options;
          // Return a dummy empty SSE stream to prevent actual network call
          final streamController = StreamController<Uint8List>();
          streamController.add(Uint8List.fromList('data: [DONE]\n\n'.codeUnits));
          streamController.close();

          return handler.resolve(
            Response<ResponseBody>(
              requestOptions: options,
              statusCode: 200,
              data: ResponseBody(
                streamController.stream,
                200,
                headers: {
                  'content-type': ['text/event-stream'],
                },
              ),
            ),
          );
        },
      ));

      final adapter = OpenAICompatibleAdapter(
        apiKey: 'test-key',
        baseUrl: 'http://localhost:20128/v1',
        dio: testDio,
      );

      final history = [
        ChatMessage(
          id: 'msg-1',
          sessionId: 'ses_history_fallback',
          role: MessageRole.user,
          content: 'Hello',
        ),
      ];

      const config = GenerationConfig(
        model: 'ag/gemini-3.8-flash-high',
      );

      // Call with explicit sessionId
      final stream = await adapter.sendMessageStream(
        history: history,
        systemPrompt: 'You are an assistant.',
        config: config,
        sessionId: 'ses_explicit_123',
      );
      await stream.drain();

      expect(capturedOptions, isNotNull);
      final headers = capturedOptions!.headers;
      expect(headers['X-Session-Id'], 'ses_explicit_123');
      expect(headers['session-id'], 'ses_explicit_123');
      expect(headers['x-session-id'], 'ses_explicit_123');
      expect(headers['x-session-affinity'], 'ses_explicit_123');

      final body = capturedOptions!.data as Map<String, dynamic>;
      expect(body['session_id'], 'ses_explicit_123');
      expect(body['prompt_cache_key'], 'ses_explicit_123');
      expect(body['conversation_id'], 'ses_explicit_123');
      expect(body['user'], 'user_ses_explicit_123');
    });

    test('OpenAICompatibleAdapter falls back to history sessionId when explicit sessionId is omitted', () async {
      RequestOptions? capturedOptions;

      final testDio = Dio();
      testDio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedOptions = options;
          final streamController = StreamController<Uint8List>();
          streamController.add(Uint8List.fromList('data: [DONE]\n\n'.codeUnits));
          streamController.close();

          return handler.resolve(
            Response<ResponseBody>(
              requestOptions: options,
              statusCode: 200,
              data: ResponseBody(
                streamController.stream,
                200,
                headers: {
                  'content-type': ['text/event-stream'],
                },
              ),
            ),
          );
        },
      ));

      final adapter = OpenAICompatibleAdapter(
        apiKey: 'test-key',
        baseUrl: 'http://localhost:20128/v1',
        dio: testDio,
      );

      final history = [
        ChatMessage(
          id: 'msg-1',
          sessionId: 'ses_history_fallback_456',
          role: MessageRole.user,
          content: 'Hello',
        ),
      ];

      const config = GenerationConfig(
        model: 'ag/gemini-3.8-flash-high',
      );

      final stream = await adapter.sendMessageStream(
        history: history,
        systemPrompt: 'You are an assistant.',
        config: config,
      );
      await stream.drain();

      expect(capturedOptions, isNotNull);
      final headers = capturedOptions!.headers;
      expect(headers['X-Session-Id'], 'ses_history_fallback_456');
      expect(headers['session-id'], 'ses_history_fallback_456');
      expect(headers['x-session-id'], 'ses_history_fallback_456');
      expect(headers['x-session-affinity'], 'ses_history_fallback_456');

      final body = capturedOptions!.data as Map<String, dynamic>;
      expect(body['session_id'], 'ses_history_fallback_456');
      expect(body['prompt_cache_key'], 'ses_history_fallback_456');
      expect(body['conversation_id'], 'ses_history_fallback_456');
    });

    test('AnthropicAdapter injects session affinity headers and metadata.user_id', () async {
      RequestOptions? capturedOptions;

      final testDio = Dio();
      testDio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedOptions = options;
          final streamController = StreamController<Uint8List>();
          streamController.add(Uint8List.fromList('event: ping\ndata: {}\n\n'.codeUnits));
          streamController.close();

          return handler.resolve(
            Response<ResponseBody>(
              requestOptions: options,
              statusCode: 200,
              data: ResponseBody(
                streamController.stream,
                200,
                headers: {
                  'content-type': ['text/event-stream'],
                },
              ),
            ),
          );
        },
      ));

      final adapter = AnthropicAdapter(
        apiKey: 'test-key',
        baseUrl: 'http://localhost:20128/v1',
        dio: testDio,
      );

      final history = [
        ChatMessage(
          id: 'msg-1',
          sessionId: 'ses_anthropic_history',
          role: MessageRole.user,
          content: 'Hello Claude',
        ),
      ];

      const config = GenerationConfig(
        model: 'claude-3-7-sonnet-20250219',
      );

      final stream = await adapter.sendMessageStream(
        history: history,
        systemPrompt: 'You are Claude.',
        config: config,
        sessionId: 'ses_anthropic_789',
      );
      await stream.drain();

      expect(capturedOptions, isNotNull);
      final headers = capturedOptions!.headers;
      expect(headers['X-Session-Id'], 'ses_anthropic_789');
      expect(headers['session-id'], 'ses_anthropic_789');
      expect(headers['x-session-id'], 'ses_anthropic_789');
      expect(headers['x-session-affinity'], 'ses_anthropic_789');
      expect(headers['x-claude-code-session-id'], 'ses_anthropic_789');

      final body = capturedOptions!.data as Map<String, dynamic>;
      expect(body['metadata'], isNotNull);
      expect(body['metadata']['user_id'], '_session_ses_anthropic_789');
    });
  });
}
