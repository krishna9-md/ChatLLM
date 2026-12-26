import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/chat/models/chat_session.dart';

void main() {
  group('Defensive Parsing & Type Resilience Tests', () {
    test('ChatMessage.fromMap parses numbers and dates defensively', () {
      final map = {
        'id': 'msg_123',
        'sessionId': 'session_abc',
        'role': 'assistant',
        'content': 'Hello world',
        'timestamp': '1726500000000', // String timestamp
        'inputTokens': 500.0, // double instead of int
        'outputTokens': '250', // String instead of int
        'totalTokens': 750, // int
        'cachedTokens': 300.0, // double
        'cacheHitRate': 60, // int instead of double
      };

      final msg = ChatMessage.fromMap(map);
      expect(msg.id, 'msg_123');
      expect(msg.inputTokens, 500);
      expect(msg.outputTokens, 250);
      expect(msg.totalTokens, 750);
      expect(msg.cachedTokens, 300);
      expect(msg.cacheHitRate, 60.0);
      expect(msg.timestamp.millisecondsSinceEpoch, 1726500000000);
    });

    test('ChatSession.fromMap handles string or num timestamps safely', () {
      final map = {
        'id': 'session_test',
        'title': 'Test Chat',
        'agentPresetId': 'general',
        'createdAt': '1726500000000',
        'updatedAt': 1726500500000.0, // double
      };

      final session = ChatSession.fromMap(map);
      expect(session.id, 'session_test');
      expect(session.title, 'Test Chat');
      expect(session.createdAt.millisecondsSinceEpoch, 1726500000000);
      expect(session.updatedAt.millisecondsSinceEpoch, 1726500500000);
    });
  });
}
