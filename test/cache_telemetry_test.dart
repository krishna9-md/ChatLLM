import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Cache Telemetry Extraction Tests', () {
    ({int? inputTokens, int? outputTokens, int? totalTokens, int? cachedTokens, double? cacheHitRate}) parseTelemetry(
        Map<String, dynamic> usage) {
      final inputTokens = (usage['prompt_tokens'] as num?)?.toInt() ??
          (usage['input_tokens'] as num?)?.toInt() ??
          (usage['promptTokenCount'] as num?)?.toInt();

      final outputTokens = (usage['completion_tokens'] as num?)?.toInt() ??
          (usage['output_tokens'] as num?)?.toInt() ??
          (usage['candidatesTokenCount'] as num?)?.toInt();

      final totalTokens = (usage['total_tokens'] as num?)?.toInt() ??
          (usage['totalTokenCount'] as num?)?.toInt() ??
          (((inputTokens ?? 0) + (outputTokens ?? 0)) > 0 ? ((inputTokens ?? 0) + (outputTokens ?? 0)) : null);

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

      int? finalCached;
      if (cached != null && cached > 0) {
        finalCached = cached;
      }

      double? hitRate;
      if (inputTokens != null && finalCached != null) {
        final effectivePromptTokens = (finalCached > inputTokens) ? (inputTokens + finalCached) : inputTokens;
        if (effectivePromptTokens > 0) {
          hitRate = (finalCached / effectivePromptTokens) * 100;
          if (hitRate > 100.0) hitRate = 100.0;
        }
      }

      return (
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        totalTokens: totalTokens,
        cachedTokens: finalCached,
        cacheHitRate: hitRate,
      );
    }

    test('extracts standard OpenAI & OpenRouter cached tokens', () {
      final usage = {
        'prompt_tokens': 1000,
        'completion_tokens': 200,
        'total_tokens': 1200,
        'prompt_tokens_details': {'cached_tokens': 750},
      };
      final result = parseTelemetry(usage);
      expect(result.cachedTokens, 750);
      expect(result.inputTokens, 1000);
      expect(result.cacheHitRate, 75.0);
    });

    test('extracts Google Gemini camelCase metadata (cachedContentTokenCount & promptTokenCount)', () {
      final usage = {
        'promptTokenCount': 40000,
        'candidatesTokenCount': 1000,
        'totalTokenCount': 41000,
        'cachedContentTokenCount': 30000,
      };
      final result = parseTelemetry(usage);
      expect(result.cachedTokens, 30000);
      expect(result.inputTokens, 40000);
      expect(result.outputTokens, 1000);
      expect(result.totalTokens, 41000);
      expect(result.cacheHitRate, 75.0);
    });

    test('extracts LiteLLM and Ollama root-level cached_tokens', () {
      final usage = {
        'prompt_tokens': 2000,
        'completion_tokens': 300,
        'total_tokens': 2300,
        'cached_tokens': 1500,
      };
      final result = parseTelemetry(usage);
      expect(result.cachedTokens, 1500);
      expect(result.cacheHitRate, 75.0);
    });

    test('extracts DeepSeek prompt_cache_hit_tokens', () {
      final usage = {
        'prompt_tokens': 4000,
        'completion_tokens': 300,
        'total_tokens': 4300,
        'prompt_cache_hit_tokens': 3200,
        'prompt_cache_miss_tokens': 800,
      };
      final result = parseTelemetry(usage);
      expect(result.cachedTokens, 3200);
      expect(result.cacheHitRate, 80.0);
    });

    test('extracts Anthropic native where cached tokens exceeds uncached input_tokens', () {
      final usage = {
        'input_tokens': 500, // uncached
        'output_tokens': 200,
        'cache_read_input_tokens': 1500, // cached
      };
      final result = parseTelemetry(usage);
      expect(result.cachedTokens, 1500);
      expect(result.inputTokens, 500);
      // Effective total prompt: 500 + 1500 = 2000. Hit rate: (1500 / 2000) * 100 = 75%
      expect(result.cacheHitRate, 75.0);
    });
  });
}
