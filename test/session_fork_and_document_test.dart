import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/core/services/document_service.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/chat/models/chat_session.dart';

void main() {
  group('Full Markdown Ingestion & Safety Cap Tests', () {
    test('maxExtractedCharacters is set to 1,000,000 characters', () {
      expect(DocumentService.maxExtractedCharacters, 1000000);
    });

    test('processFile ingests full markdown file exceeding 100k characters without truncation', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_md_test_');
      try {
        final mdFile = File('${tempDir.path}/large_spec.md');
        // Generate a 120,000 character markdown file (exceeds old 100k limit)
        final contentBuffer = StringBuffer('# Large Architecture Spec\n\n');
        while (contentBuffer.length < 120000) {
          contentBuffer.writeln('This is a detailed technical specification section with architecture invariants.');
        }
        final originalContent = contentBuffer.toString();
        await mdFile.writeAsString(originalContent);

        final staged = await DocumentService.processFile(mdFile);
        expect(staged.name, 'large_spec.md');
        expect(staged.fileType, DocumentType.document);
        expect(staged.extractedText.length, originalContent.trim().length);
        expect(staged.extractedText, isNot(contains('[Document truncated')));
        expect(staged.extractedText, startsWith('# Large Architecture Spec'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('processFile caps at 1M characters to protect SQLite CursorWindow', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_md_overflow_');
      try {
        final hugeFile = File('${tempDir.path}/huge.txt');
        // Create a file exceeding 1,000,000 characters
        final buffer = StringBuffer();
        final chunk = '1234567890' * 100; // 1000 chars
        for (int i = 0; i < 1050; i++) {
          buffer.write(chunk);
        }
        await hugeFile.writeAsString(buffer.toString());

        final staged = await DocumentService.processFile(hugeFile);
        expect(staged.extractedText, contains('[Document truncated at 1M characters to prevent SQLite CursorWindow overflow]'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('test robust XML attachment parser vs edge cases', () {
      final xmlAttachmentRegex = RegExp(
        r'<attachment\s+filename="([^"]*)"(?:\s+size="([^"]*)")?(?:\s+type="([^"]*)")?>([\s\S]*?)</attachment>',
        caseSensitive: false,
      );

      final legacyRegex = RegExp(
        r'\[ATTACHED FILE:\s*([^\r\n]+)\]\s*([\s\S]*?)\[END ATTACHED FILE\]',
        caseSensitive: false,
      );

      void checkXml(String name, String content, String userQuery) {
        final buffer = StringBuffer();
        final safeContent = content.replaceAll('</attachment>', '&lt;/attachment&gt;');
        buffer.writeln('<attachment filename="$name" size="1.2 KB" type="document">');
        buffer.writeln(safeContent);
        buffer.writeln('</attachment>\n');
        if (userQuery.isNotEmpty) buffer.writeln(userQuery);

        final messageContent = buffer.toString().trim();
        final docs = <String>[];
        var cleanPrompt = messageContent.replaceAllMapped(xmlAttachmentRegex, (m) {
          final fileName = m.group(1) ?? 'Document';
          final body = (m.group(4) ?? '').replaceAll('&lt;/attachment&gt;', '</attachment>');
          expect(body.isNotEmpty, true);
          docs.add(fileName);
          return '';
        }).trim();

        // Also run legacy fallback
        cleanPrompt = cleanPrompt.replaceAllMapped(legacyRegex, (m) {
          final header = m.group(1) ?? '';
          String fileName = header;
          if (header.contains(' • ')) {
            fileName = header.substring(0, header.lastIndexOf(' • ')).trim();
          }
          docs.add(fileName);
          return '';
        }).trim();

        expect(docs.length, greaterThanOrEqualTo(1));
        expect(docs.first, name);
        expect(cleanPrompt, userQuery);
      }

      checkXml('Normal.md', '# Title\nHello world', 'ringkas ini');
      checkXml('[v1.0] Spec.md', '# Title\nHello world', 'ringkas ini');
      checkXml('Report [2026].md', '# Title\nHello world', 'ringkas ini');
      checkXml('Report • 2026.md', '# Title\nHello world', 'ringkas ini');
      checkXml('Chapter 1 • Intro.md', '# Title\nHello world', 'ringkas ini');
      checkXml('README.md', 'Documentation with [ATTACHED FILE: sample.txt • 1 KB]\nfoo\n[END ATTACHED FILE]\nMore text', 'ringkas ini');
      checkXml('Notes (draft).md', 'Just some notes\r\nline 2\r\nline 3', 'ringkas ini');
      checkXml('File with tag.md', 'Code sample:\n</attachment>\nMore code', 'ringkas ini');

      // Test legacy parsing fallback
      void checkLegacy(String name, String content, String userQuery) {
        final buffer = StringBuffer();
        buffer.writeln('[ATTACHED FILE: $name • 1.2 KB]');
        buffer.writeln(content);
        buffer.writeln('[END ATTACHED FILE]\n');
        if (userQuery.isNotEmpty) buffer.writeln(userQuery);

        final messageContent = buffer.toString().trim();
        final docs = <String>[];
        var cleanPrompt = messageContent.replaceAllMapped(xmlAttachmentRegex, (m) {
          docs.add(m.group(1) ?? 'Document');
          return '';
        }).trim();

        cleanPrompt = cleanPrompt.replaceAllMapped(legacyRegex, (m) {
          final header = m.group(1) ?? '';
          String fileName = header;
          if (header.contains(' • ')) {
            fileName = header.substring(0, header.lastIndexOf(' • ')).trim();
          }
          docs.add(fileName);
          return '';
        }).trim();

        expect(docs.length, greaterThanOrEqualTo(1));
        expect(docs.first, name);
        expect(cleanPrompt, userQuery);
      }

      checkLegacy('OldDoc.md', '# Content\nHello old', 'ringkas ini');
      checkLegacy('Old [v1].md', '# Content\nHello old', 'ringkas ini');
      checkLegacy('Old • Title.md', '# Content\nHello old', 'ringkas ini');
    });

    test('test Claude Artifacts XML parsing keeps nested markdown code blocks intact', () {
      final artifactRegex = RegExp(
        r'<(?:antArtifact|artifact)\s+([^>]*?)>([\s\S]*?)(?:<\/(?:antArtifact|artifact)>|$)',
        caseSensitive: false,
      );

      final sampleMessage = '''
Tentu, berikut file laporan yang kamu minta:

<antArtifact identifier="laporan-1" type="text/markdown" title="laporan.md">
# Laporan Analisis

Berikut langkah eksekusi:
```bash
flutter pub get
flutter test
```

## Kesimpulan
Semua modul berhasil diuji.
</antArtifact>

Silakan klik tombol simpan di atas jika ingin menyimpannya ke HP.
''';

      final matches = artifactRegex.allMatches(sampleMessage).toList();
      expect(matches.length, 1);

      final match = matches.first;
      final attrString = match.group(1) ?? '';
      final body = match.group(2) ?? '';

      final titleMatch = RegExp(r'title="([^"]*)"', caseSensitive: false).firstMatch(attrString);
      final typeMatch = RegExp(r'type="([^"]*)"', caseSensitive: false).firstMatch(attrString);

      expect(titleMatch?.group(1), 'laporan.md');
      expect(typeMatch?.group(1), 'text/markdown');

      // Crucial: The nested ```bash code block is STILL fully inside body!
      expect(body, contains('```bash\nflutter pub get\nflutter test\n```'));
      expect(body, contains('## Kesimpulan\nSemua modul berhasil diuji.'));

      // Outside text before and after artifact
      final textBefore = sampleMessage.substring(0, match.start).trim();
      final textAfter = sampleMessage.substring(match.end).trim();

      expect(textBefore, 'Tentu, berikut file laporan yang kamu minta:');
      expect(textAfter, 'Silakan klik tombol simpan di atas jika ingin menyimpannya ke HP.');
    });

    test('test unclosed streaming artifact matches up to end of string', () {
      final artifactRegex = RegExp(
        r'<(?:antArtifact|artifact)\s+([^>]*?)>([\s\S]*?)(?:<\/(?:antArtifact|artifact)>|$)',
        caseSensitive: false,
      );

      final streamingMessage = 'Tentu, ini filenya:\n\n<antArtifact identifier="stream-1" type="text/markdown" title="streaming.md">\n# Heading 1\nStreaming text without closing tag';

      final matches = artifactRegex.allMatches(streamingMessage).toList();
      expect(matches.length, 1);

      final match = matches.first;
      final body = match.group(2) ?? '';
      expect(body, contains('# Heading 1\nStreaming text without closing tag'));

      final fullMatchedText = match.group(0) ?? '';
      final isComplete = fullMatchedText.toLowerCase().contains('</antartifact>') ||
          fullMatchedText.toLowerCase().contains('</artifact>');
      expect(isComplete, false);
    });
  });

  group('Session Fork Logic & Message Integrity Simulation', () {
    test('Simulate session fork up to specific message turn', () {
      final session = ChatSession(
        id: 'session_original_123',
        title: 'Deep Architecture Discussion',
        agentPresetId: 'coding_assistant',
      );

      final messages = [
        ChatMessage(
          id: 'msg_1',
          sessionId: session.id,
          role: MessageRole.user,
          content: 'How should we architect the client-side database?',
          timestamp: DateTime(2026, 1, 1, 10, 0),
        ),
        ChatMessage(
          id: 'msg_2',
          sessionId: session.id,
          role: MessageRole.assistant,
          content: 'Use SQLite in WAL mode with Completer lock guards.',
          thinkingContent: 'Analyzing database concurrency on Android...',
          timestamp: DateTime(2026, 1, 1, 10, 1),
          inputTokens: 150,
          outputTokens: 200,
          totalTokens: 350,
        ),
        ChatMessage(
          id: 'msg_3',
          sessionId: session.id,
          role: MessageRole.user,
          content: 'What about caching strategies?',
          timestamp: DateTime(2026, 1, 1, 10, 2),
        ),
        ChatMessage(
          id: 'msg_4',
          sessionId: session.id,
          role: MessageRole.assistant,
          content: 'Use ephemeral prompt caching with cache breakpoints.',
          timestamp: DateTime(2026, 1, 1, 10, 3),
          inputTokens: 300,
          outputTokens: 180,
          totalTokens: 480,
          cachedTokens: 200,
          cacheHitRate: 66.7,
        ),
      ];

      // Fork up to msg_2 (branching at turn 1)
      final upToMessageId = 'msg_2';
      final messagesToCopy = <ChatMessage>[];
      for (final m in messages) {
        messagesToCopy.add(m);
        if (m.id == upToMessageId) break;
      }

      expect(messagesToCopy.length, 2);
      expect(messagesToCopy.first.id, 'msg_1');
      expect(messagesToCopy.last.id, 'msg_2');

      // Cloned session title and properties
      final forkedTitle = session.title.startsWith('[Fork] ')
          ? session.title
          : '[Fork] ${session.title}';
      final forkedSession = ChatSession(
        id: 'session_forked_456',
        title: forkedTitle,
        agentPresetId: session.agentPresetId,
      );

      expect(forkedSession.title, '[Fork] Deep Architecture Discussion');
      expect(forkedSession.agentPresetId, 'coding_assistant');
      expect(forkedSession.id, isNot(session.id));

      // Simulate cloned message insertion with new IDs
      final clonedMessages = messagesToCopy.map((orig) {
        return ChatMessage(
          id: 'new_${orig.id}',
          sessionId: forkedSession.id,
          role: orig.role,
          content: orig.content,
          thinkingContent: orig.thinkingContent,
          timestamp: orig.timestamp,
          inputTokens: orig.inputTokens,
          outputTokens: orig.outputTokens,
          totalTokens: orig.totalTokens,
          cachedTokens: orig.cachedTokens,
          cacheHitRate: orig.cacheHitRate,
          isAnchored: orig.isAnchored,
        );
      }).toList();

      expect(clonedMessages.length, 2);
      expect(clonedMessages[0].id, 'new_msg_1');
      expect(clonedMessages[0].sessionId, forkedSession.id);
      expect(clonedMessages[0].content, 'How should we architect the client-side database?');

      expect(clonedMessages[1].id, 'new_msg_2');
      expect(clonedMessages[1].sessionId, forkedSession.id);
      expect(clonedMessages[1].thinkingContent, 'Analyzing database concurrency on Android...');
      expect(clonedMessages[1].totalTokens, 350);
    });
  });
}
