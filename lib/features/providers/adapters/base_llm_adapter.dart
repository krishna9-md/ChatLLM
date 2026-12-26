import 'dart:async';
import 'package:dio/dio.dart';
import '../../../core/constants/constants.dart';
import '../../chat/models/chat_message.dart';
import '../../tools/agent_tool.dart';

class LLMResponseChunk {
  final String? textDelta;
  final String? thinkingDelta; // For extended thinking streaming
  final List<ToolCall>? toolCalls;
  final bool isFinished;
  final String? finishReason; // 'stop', 'length', 'max_tokens', etc.

  // Telemetry metrics
  final int? inputTokens;
  final int? outputTokens;
  final int? totalTokens;
  final int? cachedTokens;
  final double? cacheHitRate;

  LLMResponseChunk({
    this.textDelta,
    this.thinkingDelta,
    this.toolCalls,
    this.isFinished = false,
    this.finishReason,
    this.inputTokens,
    this.outputTokens,
    this.totalTokens,
    this.cachedTokens,
    this.cacheHitRate,
  });
}

class GenerationConfig {
  final String model;
  final double temperature;
  final bool extendedThinking;
  final String thinkingMode; // 'auto', 'adaptive', or 'manual'
  final int thinkingBudgetTokens; // e.g. 2048, 8000
  final String reasoningEffort; // 'default', 'none', 'adaptive', 'low', 'medium', 'high', 'xhigh', 'max'
  final int maxOutputTokens; // e.g. 4096, 8192
  final int contextWindowTokens; // e.g. 128000, 200000

  const GenerationConfig({
    required this.model,
    this.temperature = 0.7,
    this.extendedThinking = false,
    this.thinkingMode = AppConstants.defaultThinkingBudgetMode,
    this.thinkingBudgetTokens = 4096,
    this.reasoningEffort = AppConstants.defaultReasoningEffort,
    this.maxOutputTokens = 8192,
    this.contextWindowTokens = 128000,
  });
}

abstract class BaseLLMAdapter {
  Future<Stream<LLMResponseChunk>> sendMessageStream({
    required List<ChatMessage> history,
    required String systemPrompt,
    required GenerationConfig config,
    List<AgentTool> tools = const [],
    CancelToken? cancelToken,
    String? sessionId,
  });
}
