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

class OpenAICompatibleAdapter implements BaseLLMAdapter {
  final String apiKey;
  final String baseUrl;
  final Dio _dio;

  OpenAICompatibleAdapter({
    required this.apiKey,
    String? baseUrl,
    Dio? dio,
  })  : baseUrl = baseUrl ?? AppConstants.defaultOpenAIBaseUrl,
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
    required String systemPrompt,
  }) {
    final messages = <Map<String, dynamic>>[];

    if (systemPrompt.isNotEmpty) {
      messages.add({
        'role': 'system',
        'content': systemPrompt,
        'cache_control': {'type': 'ephemeral'},
      });
    }

    for (int i = 0; i < history.length; i++) {
      final msg = history[i];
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
          messages.add({
            'role': 'tool',
            'tool_call_id': (msg.toolCallId != null && msg.toolCallId!.isNotEmpty) ? msg.toolCallId! : 'call_default',
            'content': msg.content.isEmpty ? 'Success' : msg.content,
          });
        } else {
          // Merge directly into preceding user message to guarantee strict role alternation
          const synthesisPrompt = 'Please provide a comprehensive, direct, and well-structured answer to the user prompt above using the live research context and your knowledge base. Cite relevant sources with accurate links where appropriate. Do not output planning or search intentions—provide the actual answer directly to the user.';

          if (messages.isNotEmpty && messages.last['role'] == 'user') {
            final prev = messages.last['content'];
            if (prev is String) {
              messages.last['content'] = '$prev\n\n[LIVE RESEARCH CONTEXT]\n${msg.content}\n[END RESEARCH CONTEXT]\n$synthesisPrompt';
            } else if (prev is List) {
              (messages.last['content'] as List).add({
                'type': 'text',
                'text': '\n\n[LIVE RESEARCH CONTEXT]\n${msg.content}\n[END RESEARCH CONTEXT]\n$synthesisPrompt',
              });
            }
          } else {
            messages.add({
              'role': 'user',
              'content': '[LIVE RESEARCH CONTEXT]\n${msg.content}\n[END RESEARCH CONTEXT]\n$synthesisPrompt',
            });
          }
        }
      } else if (msg.role == MessageRole.assistant && msg.toolCalls != null && msg.toolCalls!.isNotEmpty) {
        messages.add({
          'role': 'assistant',
          'content': msg.content.isEmpty ? null : msg.content,
          'tool_calls': msg.toolCalls!.map((tc) {
            final validId = tc.id.isNotEmpty ? tc.id : 'call_${DateTime.now().millisecondsSinceEpoch}';
            return {
              'id': validId,
              'type': 'function',
              'function': {
                'name': tc.name,
                'arguments': jsonEncode(tc.arguments),
              },
            };
          }).toList(),
        });
      } else if ((msg.imagesBase64 != null && msg.imagesBase64!.isNotEmpty) ||
          (msg.transientVideoMedia != null && msg.transientVideoMedia!.isNotEmpty)) {
        final contentList = <Map<String, dynamic>>[];
        if (msg.content.isNotEmpty) {
          contentList.add({'type': 'text', 'text': msg.content});
        }
        if (msg.imagesBase64 != null) {
          for (final img in msg.imagesBase64!) {
            contentList.add({
              'type': 'image_url',
              'image_url': {'url': 'data:image/jpeg;base64,$img'},
            });
          }
        }
        if (msg.transientVideoMedia != null) {
          for (final video in msg.transientVideoMedia!) {
            if (video.sendAsNativeVideo && video.videoBase64 != null && video.videoBase64!.isNotEmpty) {
              contentList.add({
                'type': 'video_url',
                'video_url': {
                  'url': 'data:${video.mimeType};base64,${video.videoBase64}',
                },
              });
            } else if (video.keyframeImagesBase64.isNotEmpty) {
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
                  'type': 'image_url',
                  'image_url': {'url': 'data:image/jpeg;base64,${kf.base64}'},
                });
              }
            }
          }
        }
        messages.add({
          'role': msg.role.name,
          'content': contentList,
        });
      } else {
        // Skip empty assistant messages that have no tool calls to prevent OpenAI 400 Bad Request
        if (msg.role == MessageRole.assistant && msg.content.trim().isEmpty) {
          continue;
        }
        messages.add({
          'role': msg.role.name,
          'content': msg.content.isEmpty ? ' ' : msg.content,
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

    final messages = buildMessagesPayload(
      history: history,
      systemPrompt: systemPrompt,
    );

    final effectiveSessionId = (sessionId != null && sessionId.isNotEmpty)
        ? sessionId
        : (history.isNotEmpty ? history.first.sessionId : null);

    final requestBody = <String, dynamic>{
      'model': config.model,
      'messages': messages,
      'stream': true,
      // Request token & prompt cache telemetry on all OpenAI-compatible gateways
      'stream_options': {'include_usage': true},
    };

    if (effectiveSessionId != null && effectiveSessionId.isNotEmpty) {
      requestBody['session_id'] = effectiveSessionId;
      requestBody['prompt_cache_key'] = effectiveSessionId;
      requestBody['conversation_id'] = effectiveSessionId;
      requestBody['user'] = 'user_$effectiveSessionId';
    }

    final thinkingPayload = ThinkingTransform.buildOpenAIParams(config);

    if (!thinkingPayload.omitTemperature) {
      requestBody['temperature'] = config.temperature;
    }

    if (thinkingPayload.bodyFields.isNotEmpty) {
      requestBody.addAll(thinkingPayload.bodyFields);
    }

    if (config.maxOutputTokens > 0 && !requestBody.containsKey('max_completion_tokens')) {
      requestBody['max_tokens'] = config.maxOutputTokens;
    }

    if (tools.isNotEmpty) {
      requestBody['tools'] = tools.map((t) => t.toOpenAISchema()).toList();
      requestBody['tool_choice'] = 'auto';
    }

    try {
      var cleanBaseUrl = baseUrl.trim();
      while (cleanBaseUrl.endsWith('/')) {
        cleanBaseUrl = cleanBaseUrl.substring(0, cleanBaseUrl.length - 1);
      }

      final String endpoint;
      if (cleanBaseUrl.endsWith('/chat/completions')) {
        endpoint = cleanBaseUrl;
      } else if (cleanBaseUrl.endsWith('/v1')) {
        endpoint = '$cleanBaseUrl/chat/completions';
      } else {
        endpoint = '$cleanBaseUrl/v1/chat/completions';
      }

      final cleanApiKey = apiKey.trim();
      final requestHeaders = <String, dynamic>{
        'Authorization': 'Bearer $cleanApiKey',
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        'User-Agent': 'Kilo-Code/7.4.20',
        'HTTP-Referer': 'https://github.com/Little-Krishnaa/ChatLLM',
        'X-Title': 'ChatLLM',
      };
      if (effectiveSessionId != null && effectiveSessionId.isNotEmpty) {
        requestHeaders['X-Session-Id'] = effectiveSessionId;
        requestHeaders['session-id'] = effectiveSessionId;
        requestHeaders['x-session-id'] = effectiveSessionId;
        requestHeaders['x-session-affinity'] = effectiveSessionId;
      }

      Response<ResponseBody> response;
      try {
        response = await _dio.post<ResponseBody>(
          endpoint,
          data: requestBody,
          cancelToken: cancelToken,
          options: Options(
            headers: requestHeaders,
            responseType: ResponseType.stream,
          ),
        );
      } on DioException catch (e) {
        // Drain error ResponseBody stream if present so downstream error detectors see server JSON reason
        String errBody = '';
        if (e.response?.data is ResponseBody) {
          try {
            errBody = await utf8.decoder
                .bind((e.response!.data as ResponseBody).stream.cast<List<int>>())
                .join()
                .timeout(const Duration(seconds: 3));
            e.response!.data = errBody;
          } catch (_) {}
        } else {
          errBody = e.response?.data?.toString() ?? '';
        }

        // Graceful fallback retry without stream_options if an older proxy rejects it
        final errMsg = e.message ?? '';
        if (requestBody.containsKey('stream_options') &&
            (errBody.contains('stream_options') ||
             errBody.contains('extra_forbidden') ||
             errMsg.contains('stream_options'))) {
          final fallbackBody = Map<String, dynamic>.from(requestBody)..remove('stream_options');
          response = await _dio.post<ResponseBody>(
            endpoint,
            data: fallbackBody,
            cancelToken: cancelToken,
            options: Options(
              headers: requestHeaders,
              responseType: ResponseType.stream,
            ),
          );
        } else {
          rethrow;
        }
      }

      final stream = response.data!.stream;
      final toolCallAccumulator = <int, Map<String, dynamic>>{};
      var inThinkingTag = false;
      final fullTextBuffer = StringBuffer();

      int? finalInputTokens;
      int? finalOutputTokens;
      int? finalTotalTokens;
      int? finalCachedTokens;
      double? finalCacheHitRate;
      String? lastFinishReason;

      void flushAndClose() {
        if (controller.isClosed) return;

        final calls = <ToolCall>[];
        if (toolCallAccumulator.isNotEmpty) {
          for (final entry in toolCallAccumulator.values) {
            final rawId = entry['id'] as String?;
            final id = (rawId != null && rawId.isNotEmpty)
                ? rawId
                : 'call_${DateTime.now().millisecondsSinceEpoch}';
            final name = entry['name'] as String? ?? '';
            if (name.isEmpty) continue;
            final argsStr = entry['arguments'] as String? ?? '{}';
            Map<String, dynamic> parsedArgs = {};
            try {
              parsedArgs = jsonDecode(argsStr);
            } catch (_) {}
            calls.add(ToolCall(id: id, name: name, arguments: parsedArgs));
          }
        }

        // Fallback: If structured tool_calls was empty, check if model output text-based tool call (DeepSeek / Gemini text format)
        if (calls.isEmpty && fullTextBuffer.isNotEmpty) {
          final text = fullTextBuffer.toString();
          final xmlMatch = RegExp(r'<tool_call>([\s\S]*?)</tool_call>').firstMatch(text);
          final jsonBlockMatch = RegExp(r'```(?:json)?\s*(\{\s*"name":\s*"web_search"[\s\S]*?\})\s*```').firstMatch(text);
          final rawJsonMatch = RegExp(r'(\{\s*"name":\s*"web_search",\s*"arguments":\s*\{[\s\S]*?\}\s*\})').firstMatch(text);

          String? toolJsonStr;
          if (xmlMatch != null) {
            toolJsonStr = xmlMatch.group(1)?.trim();
          } else if (jsonBlockMatch != null) {
            toolJsonStr = jsonBlockMatch.group(1)?.trim();
          } else if (rawJsonMatch != null) {
            toolJsonStr = rawJsonMatch.group(1)?.trim();
          }

          if (toolJsonStr != null && toolJsonStr.isNotEmpty) {
            try {
              final parsed = jsonDecode(toolJsonStr) as Map<String, dynamic>;
              final name = parsed['name']?.toString() ?? 'web_search';
              final args = parsed['arguments'] is Map<String, dynamic>
                  ? parsed['arguments'] as Map<String, dynamic>
                  : <String, dynamic>{};
              calls.add(ToolCall(
                id: 'call_text_${DateTime.now().millisecondsSinceEpoch}',
                name: name,
                arguments: args,
              ));
            } catch (_) {}
          }
        }

        controller.add(LLMResponseChunk(
          toolCalls: calls.isNotEmpty ? calls : null,
          isFinished: true,
          finishReason: lastFinishReason,
          inputTokens: finalInputTokens,
          outputTokens: finalOutputTokens,
          totalTokens: finalTotalTokens,
          cachedTokens: finalCachedTokens,
          cacheHitRate: finalCacheHitRate,
        ));
        controller.close();
      }

      stream
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          final trimmed = line.trim();
          if (trimmed.isEmpty || !trimmed.startsWith('data:')) return;
          final dataStr = trimmed.substring(5).trim();
          if (dataStr == '[DONE]') {
            flushAndClose();
            return;
          }

          try {
            final json = jsonDecode(dataStr);

            if (json is Map && json.containsKey('error')) {
              final err = json['error'];
              final msg = err is Map ? (err['message'] ?? err.toString()) : err.toString();
              controller.addError(Exception('Provider Error: $msg'));
              controller.close();
              return;
            }

            // Parse token & prompt cache telemetry (Polymorphic extraction across OpenAI, Gemini, DeepSeek, Anthropic, LiteLLM)
            final usage = json['usage'] as Map<String, dynamic>?;
            if (usage != null) {
              finalInputTokens = (usage['prompt_tokens'] as num?)?.toInt() ??
                  (usage['input_tokens'] as num?)?.toInt() ??
                  (usage['promptTokenCount'] as num?)?.toInt() ??
                  finalInputTokens;

              finalOutputTokens = (usage['completion_tokens'] as num?)?.toInt() ??
                  (usage['output_tokens'] as num?)?.toInt() ??
                  (usage['candidatesTokenCount'] as num?)?.toInt() ??
                  finalOutputTokens;

              finalTotalTokens = (usage['total_tokens'] as num?)?.toInt() ??
                  (usage['totalTokenCount'] as num?)?.toInt() ??
                  ((finalInputTokens ?? 0) + (finalOutputTokens ?? 0));

              final promptDetails = usage['prompt_tokens_details'] as Map<String, dynamic>?;
              int? cached;

              // 1. Nested prompt_tokens_details (OpenAI, 9Router, LiteLLM, OpenRouter)
              if (promptDetails != null) {
                if (promptDetails['cached_tokens'] is num) {
                  cached = (promptDetails['cached_tokens'] as num).toInt();
                } else if (promptDetails['cache_read_input_tokens'] is num) {
                  cached = (promptDetails['cache_read_input_tokens'] as num).toInt();
                } else if (promptDetails['cache_read_tokens'] is num) {
                  cached = (promptDetails['cache_read_tokens'] as num).toInt();
                } else if (promptDetails['cached_prompt_tokens'] is num) {
                  cached = (promptDetails['cached_prompt_tokens'] as num).toInt();
                }
              }

              // 2. Google Gemini native / Vertex (camelCase and snake_case)
              if (cached == null || cached == 0) {
                if (usage['cachedContentTokenCount'] is num) {
                  cached = (usage['cachedContentTokenCount'] as num).toInt();
                } else if (usage['cached_content_token_count'] is num) {
                  cached = (usage['cached_content_token_count'] as num).toInt();
                }
              }

              // 3. DeepSeek Engine direct or router
              if (cached == null || cached == 0) {
                if (usage['prompt_cache_hit_tokens'] is num) {
                  cached = (usage['prompt_cache_hit_tokens'] as num).toInt();
                }
              }

              // 4. Anthropic / OpenRouter / Groq / LiteLLM root-level fields
              if (cached == null || cached == 0) {
                if (usage['cached_tokens'] is num) {
                  cached = (usage['cached_tokens'] as num).toInt();
                } else if (usage['cache_read_input_tokens'] is num) {
                  cached = (usage['cache_read_input_tokens'] as num).toInt();
                } else if (usage['prompt_cache_tokens'] is num) {
                  cached = (usage['prompt_cache_tokens'] as num).toInt();
                } else if (usage['cache_read_tokens'] is num) {
                  cached = (usage['cache_read_tokens'] as num).toInt();
                }
              }

              if (cached != null && cached > 0) {
                finalCachedTokens = cached;
              }

              if (finalInputTokens != null && finalCachedTokens != null) {
                final effectivePromptTokens = (finalCachedTokens! > finalInputTokens!)
                    ? (finalInputTokens! + finalCachedTokens!)
                    : finalInputTokens!;
                if (effectivePromptTokens > 0) {
                  finalCacheHitRate = (finalCachedTokens! / effectivePromptTokens) * 100;
                  if (finalCacheHitRate! > 100.0) finalCacheHitRate = 100.0;
                }
              }
            }

            final choices = json['choices'] as List<dynamic>?;
            if (choices != null && choices.isNotEmpty) {
              final finishReason = choices[0]['finish_reason'] as String?;
              if (finishReason != null && finishReason.isNotEmpty) {
                lastFinishReason = finishReason;
              }

              final delta = choices[0]['delta'] as Map<String, dynamic>?;
              if (delta != null) {
                String? reasoning = delta['reasoning_content'] as String? ??
                    delta['reasoning'] as String? ??
                    delta['thought'] as String? ??
                    delta['thinking'] as String?;

                if ((reasoning == null || reasoning.isEmpty) && delta['reasoning_details'] is List) {
                  final details = delta['reasoning_details'] as List<dynamic>;
                  final buf = StringBuffer();
                  for (final item in details) {
                    if (item is Map) {
                      final t = item['text']?.toString() ?? item['summary']?.toString() ?? '';
                      if (t.isNotEmpty) buf.write(t);
                    }
                  }
                  if (buf.isNotEmpty) reasoning = buf.toString();
                }

                if (reasoning != null && reasoning.isNotEmpty) {
                  controller.add(LLMResponseChunk(thinkingDelta: reasoning));
                }

                final text = delta['content'] as String?;
                if (text != null && text.isNotEmpty) {
                  fullTextBuffer.write(text);
                  if (text.contains('<think>')) {
                    inThinkingTag = true;
                    final parts = text.split('<think>');
                    if (parts[0].isNotEmpty) controller.add(LLMResponseChunk(textDelta: parts[0]));
                    if (parts.length > 1 && parts[1].isNotEmpty) {
                      if (parts[1].contains('</think>')) {
                        final subParts = parts[1].split('</think>');
                        controller.add(LLMResponseChunk(thinkingDelta: subParts[0]));
                        if (subParts.length > 1 && subParts[1].isNotEmpty) {
                          controller.add(LLMResponseChunk(textDelta: subParts[1]));
                        }
                        inThinkingTag = false;
                      } else {
                        controller.add(LLMResponseChunk(thinkingDelta: parts[1]));
                      }
                    }
                  } else if (inThinkingTag) {
                    if (text.contains('</think>')) {
                      final parts = text.split('</think>');
                      controller.add(LLMResponseChunk(thinkingDelta: parts[0]));
                      if (parts.length > 1 && parts[1].isNotEmpty) {
                        controller.add(LLMResponseChunk(textDelta: parts[1]));
                      }
                      inThinkingTag = false;
                    } else {
                      controller.add(LLMResponseChunk(thinkingDelta: text));
                    }
                  } else {
                    controller.add(LLMResponseChunk(textDelta: text));
                  }
                }

                final toolCalls = delta['tool_calls'] as List<dynamic>?;
                if (toolCalls != null) {
                  for (final tc in toolCalls) {
                    final index = tc['index'] as int? ?? 0;
                    toolCallAccumulator.putIfAbsent(index, () => {
                      'id': tc['id'] ?? '',
                      'name': '',
                      'arguments': '',
                    });
                    if (tc['id'] != null && (tc['id'] as String).isNotEmpty) {
                      toolCallAccumulator[index]!['id'] = tc['id'];
                    }
                    final function = tc['function'] as Map<String, dynamic>?;
                    if (function != null) {
                      if (function['name'] != null && (function['name'] as String).isNotEmpty) {
                        toolCallAccumulator[index]!['name'] = function['name'] as String;
                      }
                      if (function['arguments'] != null) {
                        toolCallAccumulator[index]!['arguments'] =
                            (toolCallAccumulator[index]!['arguments'] as String) + (function['arguments'] as String);
                      }
                    }
                  }
                }
              }
            }
          } catch (_) {
            // ignore partial JSON parse errors
          }
        },
        onError: (err) {
          if (!controller.isClosed) {
            controller.addError(err);
            controller.close();
          }
        },
        onDone: () {
          flushAndClose();
        },
        cancelOnError: true,
      );
    } on DioException catch (e) {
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
