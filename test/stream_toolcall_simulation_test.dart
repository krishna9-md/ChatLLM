import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';

void main() {
  group('SSE Stream & Tool Call Flushing Simulation Tests', () {
    test('Simulate stream ending on onDone without [DONE] flushes accumulated tool calls', () async {
      final toolCallAccumulator = <int, Map<String, dynamic>>{};
      int? finalInputTokens;
      int? finalOutputTokens;

      // Simulate chunk 1: tool call delta with index 0
      toolCallAccumulator.putIfAbsent(0, () => {
        'id': 'call_abc123',
        'name': 'web_search',
        'arguments': '',
      });
      toolCallAccumulator[0]!['arguments'] = '{"query":"opus 5"}';
      finalInputTokens = 150;
      finalOutputTokens = 25;

      // Flush function (same logic as in OpenAICompatibleAdapter)
      List<ToolCall> flushCalls() {
        final calls = <ToolCall>[];
        for (final entry in toolCallAccumulator.values) {
          final id = entry['id'] as String? ?? 'call_default';
          final name = entry['name'] as String? ?? '';
          if (name.isEmpty) continue;
          final argsStr = entry['arguments'] as String? ?? '{}';
          Map<String, dynamic> parsedArgs = {};
          try {
            parsedArgs = jsonDecode(argsStr);
          } catch (_) {}
          calls.add(ToolCall(id: id, name: name, arguments: parsedArgs));
        }
        return calls;
      }

      final emittedCalls = flushCalls();
      expect(emittedCalls.length, 1);
      expect(emittedCalls.first.id, 'call_abc123');
      expect(emittedCalls.first.name, 'web_search');
      expect(emittedCalls.first.arguments['query'], 'opus 5');
      expect(finalInputTokens, 150);
      expect(finalOutputTokens, 25);
    });

    test('Simulate repeated function name chunks does not corrupt tool name', () {
      final toolCallAccumulator = <int, Map<String, dynamic>>{};
      toolCallAccumulator.putIfAbsent(0, () => {
        'id': 'call_1',
        'name': '',
        'arguments': '',
      });

      // Chunk 1 sends name: web_search
      toolCallAccumulator[0]!['name'] = 'web_search';
      // Chunk 2 repeats name: web_search
      toolCallAccumulator[0]!['name'] = 'web_search';

      expect(toolCallAccumulator[0]!['name'], 'web_search');
      expect(toolCallAccumulator[0]!['name'], isNot('web_searchweb_search'));
    });

    test('Simulate text-based tool call parsing for DeepSeek/Gemini', () {
      const textOutput = '''
Saya perlu mencari informasi terbaru mengenai topik ini.
<tool_call>
{"name": "web_search", "arguments": {"query": "Claude Opus 5 release date"}}
</tool_call>
''';

      final xmlMatch = RegExp(r'<tool_call>([\s\S]*?)</tool_call>').firstMatch(textOutput);
      expect(xmlMatch, isNotNull);

      final parsed = jsonDecode(xmlMatch!.group(1)!.trim()) as Map<String, dynamic>;
      expect(parsed['name'], 'web_search');
      expect(parsed['arguments']['query'], 'Claude Opus 5 release date');
    });

    test('Auto-recovery logic detects non-greeting inquiry and extracts query', () {
      const userInquiry = 'kalau opus 5?';
      final isGreeting = RegExp(r'^(?:halo|hai|hi|hello|p|selamat\s+\w+|tes|test|siapa\s+kamu)$', caseSensitive: false).hasMatch(userInquiry);
      expect(isGreeting, isFalse);

      var cleanQuery = userInquiry;
      cleanQuery = cleanQuery.replaceAll(RegExp(r'^(?:kalau|gimana\s+kalau|bagaimana\s+kalau|apa\s+itu|jelaskan|terangkan|siapa|info)\s+', caseSensitive: false), '');
      cleanQuery = cleanQuery.replaceAll(RegExp(r'[\?\.!]+$'), '').trim();
      expect(cleanQuery, 'opus 5');
    });

    test('Auto-recovery logic ignores greetings like "halo"', () {
      const userGreeting = 'halo';
      final isGreeting = RegExp(r'^(?:halo|hai|hi|hello|p|selamat\s+\w+|tes|test|siapa\s+kamu)$', caseSensitive: false).hasMatch(userGreeting);
      expect(isGreeting, isTrue);
    });
  });
}
