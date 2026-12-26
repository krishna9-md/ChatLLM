import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';

void main() {
  group('Session Compaction Tests', () {
    test('ChatMessage parses checkpoint delimiters and metrics correctly', () {
      const content = '''[COMPACTED_CHECKPOINT: previousTokens=40420, newTokens=1250]
### 1. Core Topic & Objective
- R&D Sistem Pengapian & Proteksi ECU
### 2. Architecture Decisions
- Optocoupler PC817 chosen for natural low-pass filtering.
[END_COMPACTED_CHECKPOINT]''';

      final msg = ChatMessage(
        id: 'chk_1',
        role: MessageRole.user,
        content: content,
      );

      expect(msg.isCompactedCheckpoint, isTrue);
      expect(msg.checkpointPreviousTokens, 40420);
      expect(msg.checkpointNewTokens, 1250);
      expect(msg.checkpointSummary, contains('### 1. Core Topic & Objective'));
      expect(msg.checkpointSummary, contains('Optocoupler PC817 chosen'));
      expect(msg.checkpointSummary, isNot(contains('[COMPACTED_CHECKPOINT')));
      expect(msg.checkpointSummary, isNot(contains('[END_COMPACTED_CHECKPOINT]')));
    });

    test('Regular user message is not marked as checkpoint', () {
      final msg = ChatMessage(
        id: 'msg_1',
        role: MessageRole.user,
        content: 'Halo apa kabar?',
      );

      expect(msg.isCompactedCheckpoint, isFalse);
      expect(msg.checkpointPreviousTokens, isNull);
      expect(msg.checkpointNewTokens, isNull);
      expect(msg.checkpointSummary, 'Halo apa kabar?');
    });

    test('Checkpoint boundary isolates effective history', () {
      final messages = [
        ChatMessage(id: '1', role: MessageRole.user, content: 'Old Turn 1'),
        ChatMessage(id: '2', role: MessageRole.assistant, content: 'Old Reply 1'),
        ChatMessage(id: '3', role: MessageRole.user, content: 'Old Turn 2'),
        ChatMessage(
          id: '4',
          role: MessageRole.user,
          content: '[COMPACTED_CHECKPOINT: previousTokens=10000, newTokens=500]\nSummary\n[END_COMPACTED_CHECKPOINT]',
        ),
        ChatMessage(id: '5', role: MessageRole.assistant, content: 'Understood checkpoint.'),
        ChatMessage(id: '6', role: MessageRole.user, content: 'New question after compact'),
      ];

      final checkpointIdx = messages.lastIndexWhere((m) => m.isCompactedCheckpoint);
      expect(checkpointIdx, 3);

      final effective = messages.sublist(checkpointIdx);
      expect(effective.length, 3);
      expect(effective[0].id, '4');
      expect(effective[1].id, '5');
      expect(effective[2].id, '6');
    });
  });
}
