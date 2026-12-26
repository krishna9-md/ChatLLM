import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/chat/views/chat_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChatMessage Tool Call Model & Serialization Tests', () {
    test('ChatMessage correctly stores and retrieves toolCalls', () {
      const toolCall = ToolCall(
        id: 'call_1024872',
        name: 'code_interpreter',
        arguments: {'code': 'const a = 10; return a * 2;'},
      );

      final msg = ChatMessage(
        id: 'msg_tool_1',
        role: MessageRole.tool,
        content: 'Result: 20',
        toolCallId: 'call_1024872',
        toolCalls: const [toolCall],
      );

      expect(msg.role, MessageRole.tool);
      expect(msg.toolCallId, 'call_1024872');
      expect(msg.primaryToolName, 'code_interpreter');
      expect(msg.primaryToolArguments?['code'], 'const a = 10; return a * 2;');
      expect(msg.toolCommandSnippet, 'const a = 10; return a * 2;');

      final map = msg.toMap();
      expect(map['toolCallId'], 'call_1024872');
      expect(map['toolCalls'], isNotNull);

      final decoded = ChatMessage.fromMap(map);
      expect(decoded.id, msg.id);
      expect(decoded.role, MessageRole.tool);
      expect(decoded.toolCallId, 'call_1024872');
      expect(decoded.primaryToolName, 'code_interpreter');
      expect(decoded.primaryToolArguments?['code'], 'const a = 10; return a * 2;');
      expect(decoded.toolCommandSnippet, 'const a = 10; return a * 2;');
    });

    test('Defensively parses toolCalls when arguments are JSON-stringified', () {
      final rawMap = {
        'id': 'msg_tool_2',
        'role': 'tool',
        'content': 'Fetched URL contents',
        'toolCallId': 'call_fetch_1',
        'toolCalls': jsonEncode([
          {
            'id': 'call_fetch_1',
            'type': 'function',
            'function': {
              'name': 'web_fetch',
              'arguments': '{"url": "https://example.com/api"}',
            },
          }
        ]),
        'timestamp': DateTime.now().millisecondsSinceEpoch,
      };

      final msg = ChatMessage.fromMap(rawMap);
      expect(msg.primaryToolName, 'web_fetch');
      expect(msg.primaryToolArguments?['url'], 'https://example.com/api');
      expect(msg.toolCommandSnippet, 'https://example.com/api');
    });

    test('toolCommandSnippet extracts query for web_search', () {
      final msg = ChatMessage(
        id: 'msg_search_1',
        role: MessageRole.tool,
        content: 'Search results for query',
        toolCallId: 'call_search_1',
        toolCalls: const [
          ToolCall(
            id: 'call_search_1',
            name: 'web_search',
            arguments: {'query': 'flutter sse streaming best practices'},
          ),
        ],
      );

      expect(msg.primaryToolName, 'web_search');
      expect(msg.toolCommandSnippet, 'flutter sse streaming best practices');
    });
  });

  group('CliToolMessage UI Widget Tests', () {
    testWidgets('Renders tool name chip, running indicator, and intent text', (tester) async {
      final precedingAssistant = ChatMessage(
        id: 'asst_1',
        role: MessageRole.assistant,
        content: 'Saya akan menganalisis dataset CSV menggunakan code_interpreter untuk menghitung agregasi...',
      );

      final toolMsg = ChatMessage(
        id: 'tool_1',
        role: MessageRole.tool,
        content: 'Console output:\nProcessing 1971 rows...\n\nResult: {"rpm_max": 6256}',
        toolCallId: 'call_1024872',
        toolCalls: const [
          ToolCall(
            id: 'call_1024872',
            name: 'code_interpreter',
            arguments: {
              'code': '// Hitung RPM maksimum\nconst rows = parseCsv(getAttachedFile("telemetry.csv"));\nreturn Math.max(...rows.map(r => r.rpm));',
            },
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CliToolMessage(
              message: toolMsg,
              isExecuting: true,
              precedingAssistant: precedingAssistant,
            ),
          ),
        ),
      );

      // Verify tool name chip
      expect(find.text('code_interpreter'), findsOneWidget);
      // Verify running status
      expect(find.text('Running...'), findsOneWidget);
      // Verify intent line
      expect(find.textContaining('Intent: Saya akan menganalisis dataset CSV'), findsOneWidget);
      // Verify collapsed hint
      expect(find.text('tap to view'), findsOneWidget);
    });

    testWidgets('Tapping expands Command (Input) and Output (Result) boxes with copy buttons', (tester) async {
      final toolMsg = ChatMessage(
        id: 'tool_2',
        role: MessageRole.tool,
        content: 'Result: {"total": 42}',
        toolCallId: 'call_calc_1',
        toolCalls: const [
          ToolCall(
            id: 'call_calc_1',
            name: 'code_interpreter',
            arguments: {'code': 'return 21 * 2;'},
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CliToolMessage(
                message: toolMsg,
                isExecuting: false,
              ),
            ),
          ),
        ),
      );

      // Initially collapsed: Command box not visible
      expect(find.text('▼ Command (Input)'), findsNothing);
      expect(find.text('Completed'), findsOneWidget);

      // Tap on the card header to expand
      await tester.tap(find.text('code_interpreter'));
      await tester.pumpAndSettle();

      // Now expanded: Command box and Output box are visible
      expect(find.text('▼ Command (Input)'), findsOneWidget);
      expect(find.text('javascript'), findsOneWidget);
      expect(find.text('return 21 * 2;'), findsOneWidget);
      expect(find.text('▲ Output (Result)'), findsOneWidget);
      expect(find.text('Result: {"total": 42}'), findsOneWidget);

      // Verify copy buttons exist
      expect(find.text('⎘ copy'), findsNWidgets(2));

      // Tap to collapse again
      await tester.tap(find.text('code_interpreter'));
      await tester.pumpAndSettle();

      expect(find.text('▼ Command (Input)'), findsNothing);
    });

    testWidgets('Renders error status when content contains execution error', (tester) async {
      final toolMsg = ChatMessage(
        id: 'tool_3',
        role: MessageRole.tool,
        content: 'Error: Execution timed out (exceeded 7 seconds limit). Avoid infinite loops.',
        toolCallId: 'call_err_1',
        toolCalls: const [
          ToolCall(
            id: 'call_err_1',
            name: 'code_interpreter',
            arguments: {'code': 'while(true){}'},
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CliToolMessage(
              message: toolMsg,
              isExecuting: false,
            ),
          ),
        ),
      );

      expect(find.text('code_interpreter'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.textContaining('Execution timed out'), findsOneWidget);
    });

    testWidgets('Backward compatibility: resolves toolCalls from precedingAssistant if toolCalls on toolMsg was omitted', (tester) async {
      final precedingAssistant = ChatMessage(
        id: 'asst_legacy',
        role: MessageRole.assistant,
        content: 'Melakukan pencarian informasi terkini...',
        toolCalls: const [
          ToolCall(
            id: 'call_search_legacy',
            name: 'web_search',
            arguments: {'query': 'DeepSeek V3 benchmark results'},
          ),
        ],
      );

      // Legacy tool message with no toolCalls of its own
      final legacyToolMsg = ChatMessage(
        id: 'tool_legacy',
        role: MessageRole.tool,
        content: 'Search results for DeepSeek V3 benchmark results: 5 sources found.',
        toolCallId: 'call_search_legacy',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CliToolMessage(
              message: legacyToolMsg,
              isExecuting: false,
              precedingAssistant: precedingAssistant,
            ),
          ),
        ),
      );

      // Verified fallback matched 'web_search'
      expect(find.text('web_search'), findsOneWidget);
      expect(find.textContaining('Intent: Melakukan pencarian informasi terkini...'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);

      // Evidence inspection button is present for web_search
      expect(find.text('Evidence'), findsOneWidget);
    });
  });
}
