import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import '../../../core/constants/constants.dart';
import '../../../core/services/thinking_transform.dart';
import '../../chat/models/chat_message.dart';
import '../../tools/agent_tool.dart';
import 'base_llm_adapter.dart';

class AnthropicAdapter implements BaseLLMAdapter {
  final String apiKey;
  final String baseUrl;
  final Dio _dio;

  AnthropicAdapter({
    required this.apiKey,
    String? baseUrl,
    Dio? dio,
  })  : baseUrl = baseUrl ?? AppConstants.defaultAnthropicBaseUrl,
        _dio = dio ?? _createDefaultDio();

  static Dio _createDefaultDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 45),
        receiveTimeout: const Duration(minutes: 10),
      ),
    );
    if (!kIsWeb) {
      dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.idleTimeout = const Duration(seconds: 180);
          client.connectionTimeout = const Duration(seconds: 45);
          return client;
        },
      );
    }
    return dio;
  }

  static List<Map<String, dynamic>> buildMessagesPayload({
    required List<ChatMessage> history,
  }) {
    final messages = <Map<String, dynamic>>[];

    for (int i = 0; i < history.length; i++) {
      final msg = history[i];
      if (msg.role == MessageRole.system) {
        continue;
      }

      if (msg.role == MessageRole.tool) {
        bool hasPrecedingAssistantToolCall = false;
        for (int j = i - 1; j >= 0; j--) {
          if (history[j].role == MessageRole.assistant) {
            hasPrecedingAssistantToolCall = history[j].toolCalls != null && history[j].toolCalls!.isNotEmpty;
            break;
          } else if (history[j].role == MessageRole.tool) {
            continue;
          } else {
            break;
          }
        }

        if (hasPrecedingAssistantToolCall) {
          final toolCallId = (msg.toolCallId != null && msg.toolCallId!.isNotEmpty) ? msg.toolCallId! : 'tool_default';
          final toolResultBlock = {
            'type': 'tool_result',
            'tool_use_id': toolCallId,
            'content': msg.content.isEmpty ? 'Success' : msg.content,
          };

          if (messages.isNotEmpty && messages.last['role'] == 'user' && messages.last['content'] is List) {
            (messages.last['content'] as List).add(toolResultBlock);
          } else {
            messages.add({
              'role': 'user',
              'content': [toolResultBlock],
            });
          }
        } else {
          // Merge directly into preceding user message to strictly maintain alternating roles
          const synthesisPrompt =
              'Please provide a comprehensive, direct, and well-structured answer to the user prompt above using the live research context and your knowledge base. Cite relevant sources with accurate links where appropriate. Do not output planning or search intentions—provide the actual answer directly to the user.';

          if (messages.isNotEmpty && messages.last['role'] == 'user') {
            final prev = messages.last['content'];
            if (prev is String) {
              messages.last['content'] =
                  '$prev\n\n[LIVE RESEARCH CONTEXT]\n${msg.content}\n[END RESEARCH CONTEXT]\n$synthesisPrompt';
            } else if (prev is List) {
              (messages.last['content'] as List).add({
                'type': 'text',
                'text':
                    '\n\n[LIVE RESEARCH CONTEXT]\n${msg.content}\n[END RESEARCH CONTEXT]\n$synthesisPrompt',
              });
            }
          } else {
            messages.add({
              'role': 'user',
              'content':
                  '[LIVE RESEARCH CONTEXT]\n${msg.content}\n[END RESEARCH CONTEXT]\n$synthesisPrompt',
            });
          }
        }
      } else if (msg.role == MessageRole.assistant && msg.toolCalls != null && msg.toolCalls!.isNotEmpty) {
        final contentList = <Map<String, dynamic>>[];
        if (msg.content.isNotEmpty) {
          contentList.add({'type': 'text', 'text': msg.content});
        }
        for (final tc in msg.toolCalls!) {
          contentList.add({
            'type': 'tool_use',
            'id': tc.id,
            'name': tc.name,
            'input': tc.arguments,
          });
        }
        messages.add({
          'role': 'assistant',
          'content': contentList,
        });
      } else if ((msg.imagesBase64 != null && msg.imagesBase64!.isNotEmpty) ||
          (msg.transientVideoMedia != null && msg.transientVideoMedia!.isNotEmpty)) {
        final contentList = <Map<String, dynamic>>[];
        if (msg.imagesBase64 != null) {
          for (final img in msg.imagesBase64!) {
            contentList.add({
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/jpeg',
                'data': img,
              }
            });
          }
        }
        if (msg.transientVideoMedia != null) {
          for (final video in msg.transientVideoMedia!) {
            if (video.keyframeImagesBase64.isNotEmpty) {
              contentList.add({
                'type': 'text',
                'text': '[Video Keyframes for "${video.fileName}" — ${video.keyframeImagesBase64.length} chronological frames:]',
              });
              for (int idx = 0; idx < video.keyframeImagesBase64.length; idx++) {
                final kf = video.keyframeImagesBase64[idx];
                final secStr = (kf.timestampMs / 1000.0).toStringAsFixed(1);
                contentList.add({
                  'type': 'text',
                  'text': 'Frame #${idx + 1} (t=${secStr}s):',
                });
                contentList.add({
                  'type': 'image',
                  'source': {
                    'type': 'base64',
                    'media_type': 'image/jpeg',
                    'data': kf.base64,
                  },
                });
              }
            }
          }
        }
        if (msg.content.isNotEmpty) {
          contentList.add({'type': 'text', 'text': msg.content});
        }
        messages.add({
          'role': 'user',
          'content': contentList,
        });
      } else {
        messages.add({
          'role': msg.role == MessageRole.user ? 'user' : 'assistant',
          'content': msg.content,
        });
      }
    }

    return messages;
  }

  @override
  Future<Stream<LLMResponseChunk>> sendMessageStream({
    required List<ChatMessage> history,
    required String systemPrompt,
    required GenerationConfig config,
    List<AgentTool> tools = const [],
    CancelToken? cancelToken,
    String? sessionId,
  }) async {
    final controller = StreamController<LLMResponseChunk>();

    final messages = buildMessagesPayload(history: history);

    final thinkingPayload = ThinkingTransform.buildAnthropicParams(config);
    final int maxTokens = thinkingPayload.maxTokens;
    final requestBody = <String, dynamic>{
      'model': config.model,
      'messages': messages,
      'stream': true,
    };

    if (thinkingPayload.bodyFields.isNotEmpty) {
      requestBody.addAll(thinkingPayload.bodyFields);
    }

    if (thinkingPayload.forceTemperatureOne) {
      requestBody['temperature'] = 1.0;
    } else {
      requestBody['temperature'] = config.temperature;
    }

    requestBody['max_tokens'] = maxTokens;

    if (systemPrompt.isNotEmpty) {
      // Structure system prompt with ephemeral cache control breakpoint
      requestBody['system'] = [
        {
          'type': 'text',
          'text': systemPrompt,
          'cache_control': {'type': 'ephemeral'},
        }
      ];
    }

    final effectiveSessionId = (sessionId != null && sessionId.isNotEmpty)
        ? sessionId
        : (history.isNotEmpty ? history.first.sessionId : null);

    if (effectiveSessionId != null && effectiveSessionId.isNotEmpty) {
      requestBody['metadata'] = {'user_id': '_session_$effectiveSessionId'};
    }

    if (tools.isNotEmpty) {
      requestBody['tools'] = tools.map((t) => t.toAnthropicSchema()).toList();
    }

    try {
      var cleanBaseUrl = baseUrl.trim();
      while (cleanBaseUrl.endsWith('/')) {
        cleanBaseUrl = cleanBaseUrl.substring(0, cleanBaseUrl.length - 1);
      }
      final endpoint = cleanBaseUrl.endsWith('/messages') ? cleanBaseUrl : '$cleanBaseUrl/messages';

      final requestHeaders = <String, dynamic>{
        'x-api-key': apiKey.trim(),
        'anthropic-version': AppConstants.anthropicVersion,
        'anthropic-beta': 'prompt-caching-2024-07-31',
        'content-type': 'application/json',
        'Accept': 'text/event-stream',
        'User-Agent': 'Kilo-Code/7.4.20',
      };
      if (effectiveSessionId != null && effectiveSessionId.isNotEmpty) {
        requestHeaders['X-Session-Id'] = effectiveSessionId;
        requestHeaders['session-id'] = effectiveSessionId;
        requestHeaders['x-session-id'] = effectiveSessionId;
        requestHeaders['x-session-affinity'] = effectiveSessionId;
        requestHeaders['x-claude-code-session-id'] = effectiveSessionId;
      }

      final response = await _dio.post<ResponseBody>(
        endpoint,
        data: requestBody,
        cancelToken: cancelToken,
        options: Options(
          headers: requestHeaders,
          responseType: ResponseType.stream,
        ),
      );

      final stream = response.data!.stream;

      var currentToolId = '';
      var currentToolName = '';
      var currentToolInputJson = '';
      final parsedToolCalls = <ToolCall>[];

      int? inputTokens;
      int? outputTokens;
      int? cachedTokens;
      String? stopReason;

      stream
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          final trimmed = line.trim();
          if (trimmed.isEmpty || !trimmed.startsWith('data:')) return;
          final dataStr = trimmed.substring(5).trim();

          try {
            final json = jsonDecode(dataStr);
            final type = json['type'] as String?;

            if (type == 'error') {
              final err = json['error'];
              final msg = err is Map ? (err['message'] ?? err.toString()) : (err?.toString() ?? 'Unknown Anthropic error');
              if (!controller.isClosed) {
                controller.addError(Exception('Provider Error: $msg'));
                controller.close();
              }
              return;
            } else if (type == 'message_start') {
              final messageObj = json['message'] as Map<String, dynamic>?;
              final usage = messageObj?['usage'] as Map<String, dynamic>?;
              if (usage != null) {
                final uncached = (usage['input_tokens'] as num?)?.toInt() ?? 0;
                final readCached = (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0;
                final createCached = (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0;
                // Anthropic total prompt tokens includes uncached + readCached + createCached
                inputTokens = uncached + readCached + createCached;
                // Actual prompt cache hit
                cachedTokens = readCached;
              }
            } else if (type == 'message_delta') {
              final delta = json['delta'] as Map<String, dynamic>?;
              final reason = delta?['stop_reason'] as String?;
              if (reason != null && reason.isNotEmpty) {
                stopReason = reason;
              }
              final usage = json['usage'] as Map<String, dynamic>?;
              if (usage != null) {
                outputTokens = usage['output_tokens'] as int?;
              }
            } else if (type == 'content_block_start') {
              final contentBlock = json['content_block'] as Map<String, dynamic>?;
              if (contentBlock != null && contentBlock['type'] == 'tool_use') {
                currentToolId = contentBlock['id'] as String? ?? '';
                currentToolName = contentBlock['name'] as String? ?? '';
                currentToolInputJson = '';
              }
            } else if (type == 'content_block_delta') {
              final delta = json['delta'] as Map<String, dynamic>?;
              if (delta != null) {
                final deltaType = delta['type'] as String?;
                if (deltaType == 'thinking_delta') {
                  final thinking = delta['thinking'] as String?;
                  if (thinking != null) {
                    controller.add(LLMResponseChunk(thinkingDelta: thinking));
                  }
                } else if (deltaType == 'text_delta') {
                  final text = delta['text'] as String?;
                  if (text != null) {
                    controller.add(LLMResponseChunk(textDelta: text));
                  }
                } else if (deltaType == 'input_json_delta') {
                  final partialJson = delta['partial_json'] as String?;
                  if (partialJson != null) {
                    currentToolInputJson += partialJson;
                  }
                }
              }
            } else if (type == 'content_block_stop') {
              if (currentToolId.isNotEmpty && currentToolName.isNotEmpty) {
                Map<String, dynamic> args = {};
                try {
                  args = jsonDecode(currentToolInputJson);
                } catch (_) {}
                parsedToolCalls.add(ToolCall(
                  id: currentToolId,
                  name: currentToolName,
                  arguments: args,
                ));
                currentToolId = '';
                currentToolName = '';
                currentToolInputJson = '';
              }
            } else if (type == 'message_stop') {
              final total = (inputTokens ?? 0) + (outputTokens ?? 0);
              double? hitRate;
              if (inputTokens != null && inputTokens! > 0 && cachedTokens != null && cachedTokens! > 0) {
                hitRate = (cachedTokens! / inputTokens!) * 100;
                if (hitRate > 100.0) hitRate = 100.0;
              }

              controller.add(LLMResponseChunk(
                toolCalls: parsedToolCalls.isNotEmpty ? List.from(parsedToolCalls) : null,
                isFinished: true,
                finishReason: stopReason,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                totalTokens: total > 0 ? total : null,
                cachedTokens: cachedTokens != null && cachedTokens! > 0 ? cachedTokens : null,
                cacheHitRate: hitRate,
              ));
              controller.close();
            }
          } catch (_) {
            // ignore partial JSON parse error
          }
        },
        onError: (err) {
          if (!controller.isClosed) {
            controller.addError(err);
            controller.close();
          }
        },
        onDone: () {
          if (!controller.isClosed) {
            final total = (inputTokens ?? 0) + (outputTokens ?? 0);
            double? hitRate;
            if (inputTokens != null && inputTokens! > 0 && cachedTokens != null && cachedTokens! > 0) {
              hitRate = (cachedTokens! / inputTokens!) * 100;
              if (hitRate > 100.0) hitRate = 100.0;
            }

            controller.add(LLMResponseChunk(
              toolCalls: parsedToolCalls.isNotEmpty ? List.from(parsedToolCalls) : null,
              isFinished: true,
              finishReason: stopReason,
              inputTokens: inputTokens,
              outputTokens: outputTokens,
              totalTokens: total > 0 ? total : null,
              cachedTokens: cachedTokens != null && cachedTokens! > 0 ? cachedTokens : null,
              cacheHitRate: hitRate,
            ));
            controller.close();
          }
        },
        cancelOnError: true,
      );
    } on DioException catch (e) {
      if (e.response?.data is ResponseBody) {
        try {
          final errBody = await utf8.decoder
              .bind((e.response!.data as ResponseBody).stream.cast<List<int>>())
              .join()
              .timeout(const Duration(seconds: 3));
          e.response!.data = errBody;
        } catch (_) {}
      }
      if (CancelToken.isCancel(e)) {
        controller.add(LLMResponseChunk(isFinished: true));
        controller.close();
      } else {
        controller.addError(e);
        controller.close();
      }
    } catch (e) {
      controller.addError(e);
      controller.close();
    }

    return controller.stream;
  }
}
