import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/chat/models/chat_session.dart';
import 'package:chat_llm/features/agents/models/agent_preset.dart';
import 'package:chat_llm/features/tools/web_fetch_tool.dart';
import 'package:chat_llm/features/tools/web_search_tool.dart';
import 'package:chat_llm/features/providers/adapters/base_llm_adapter.dart';
import 'package:chat_llm/core/services/document_service.dart';
import 'package:chat_llm/core/services/backup_service.dart';

void main() {
  test('ChatMessage creation, thinkingContent, and copyWith works correctly', () {
    final msg = ChatMessage(
      id: '1',
      role: MessageRole.user,
      content: 'Hello World',
      thinkingContent: 'Let me think about this...',
      inputTokens: 520,
      outputTokens: 140,
      totalTokens: 660,
      cachedTokens: 384,
      cacheHitRate: 73.8,
    );

    expect(msg.id, '1');
    expect(msg.role, MessageRole.user);
    expect(msg.content, 'Hello World');
    expect(msg.thinkingContent, 'Let me think about this...');
    expect(msg.inputTokens, 520);
    expect(msg.outputTokens, 140);
    expect(msg.totalTokens, 660);
    expect(msg.cachedTokens, 384);
    expect(msg.cacheHitRate, 73.8);

    final updated = msg.copyWith(
      content: 'Updated Content',
      thinkingContent: 'New thinking process',
    );
    expect(updated.id, '1');
    expect(updated.content, 'Updated Content');
    expect(updated.thinkingContent, 'New thinking process');
    expect(updated.inputTokens, 520);
  });

  test('ChatSession serialization and deserialization', () {
    final session = ChatSession(
      id: 'sess_1',
      title: 'Coding Discussion',
      agentPresetId: 'coding_assistant',
    );

    final map = session.toMap();
    expect(map['id'], 'sess_1');
    expect(map['title'], 'Coding Discussion');
    expect(map['agentPresetId'], 'coding_assistant');

    final restored = ChatSession.fromMap(map);
    expect(restored.id, session.id);
    expect(restored.title, session.title);
    expect(restored.agentPresetId, session.agentPresetId);
  });

  test('AgentPreset presets list and lookup', () {
    expect(AgentPreset.defaultPresets.length, greaterThanOrEqualTo(7));

    final coding = AgentPreset.getById('coding_assistant');
    expect(coding.name, 'Coding Assistant');
    expect(coding.temperature, 0.2);

    final embedded = AgentPreset.getById('embedded_engineer');
    expect(embedded.name, 'Hardware & Embedded Engineer');
    expect(embedded.temperature, 0.2);
    expect(embedded.enableWebSearch, isTrue);
    expect(embedded.systemPrompt, contains('Electronics'));
    expect(embedded.systemPrompt, contains('schematic'));
    expect(embedded.systemPrompt, contains('firmware'));

    final maker = AgentPreset.getById('maker_prototyper');
    expect(maker.name, 'Maker & Hardware Prototyper');
    expect(maker.temperature, 0.3);
    expect(maker.enableWebSearch, isTrue);
    expect(maker.systemPrompt, contains('Fabrication'));
    expect(maker.systemPrompt, contains('INTERACTIVE VISUAL BLUEPRINT'));
    expect(maker.systemPrompt, contains('dimensions'));

    final general = AgentPreset.getById('unknown_preset_id');
    expect(general.id, 'general_assistant');
  });

  test('WebFetchTool and WebSearchTool schemas validation', () {
    final fetchTool = WebFetchTool();
    expect(fetchTool.name, 'web_fetch');
    expect(fetchTool.parametersSchema['required'], contains('url'));
    expect(fetchTool.toOpenAISchema()['type'], 'function');
    expect(fetchTool.toAnthropicSchema()['name'], 'web_fetch');

    final searchTool = WebSearchTool();
    expect(searchTool.name, 'web_search');
    expect(searchTool.parametersSchema['required'], contains('query'));
    expect(searchTool.toOpenAISchema()['type'], 'function');
    expect(searchTool.toAnthropicSchema()['name'], 'web_search');
  });

  test('WebSearchTool multi-engine and Exa configuration', () {
    final searchTool = WebSearchTool(
      tavilyApiKey: 'tvly-test',
      exaApiKey: 'exa-test',
      selectedEngine: 'exa',
      searchEffort: 'deep',
    );
    expect(searchTool.selectedEngine, 'exa');
    expect(searchTool.searchEffort, 'deep');
    expect(searchTool.exaApiKey, 'exa-test');
    expect(searchTool.tavilyApiKey, 'tvly-test');
  });

  test('GenerationConfig and ReasoningEffort parameters', () {
    const config = GenerationConfig(
      model: 'claude-3-7-sonnet-20250219',
      extendedThinking: true,
      thinkingMode: 'adaptive',
      reasoningEffort: 'xhigh',
      thinkingBudgetTokens: 16000,
      maxOutputTokens: 8192,
      contextWindowTokens: 200000,
    );

    expect(config.extendedThinking, isTrue);
    expect(config.reasoningEffort, 'xhigh');
    expect(config.thinkingBudgetTokens, 16000);
    expect(config.maxOutputTokens, 8192);
    expect(config.contextWindowTokens, 200000);
  });

  test('DocumentService formatAttachmentPayload formatting', () {
    final docs = [
      StagedDocument(
        path: '/tmp/test.txt',
        name: 'test.txt',
        sizeBytes: 1024,
        extractedText: '# Hello Document',
      ),
    ];

    final formatted = DocumentService.formatAttachmentPayload(docs);
    expect(formatted, contains('filename="test.txt"'));
    expect(formatted, contains('size="1.0 KB"'));
    expect(formatted, contains('type="document"'));
    expect(formatted, contains('# Hello Document'));
    expect(formatted, contains('</attachment>'));
  });

  test('LLMResponseChunk telemetry metrics instantiation', () {
    final chunk = LLMResponseChunk(
      textDelta: 'Hello',
      inputTokens: 100,
      outputTokens: 50,
      totalTokens: 150,
      cachedTokens: 80,
      cacheHitRate: 80.0,
      isFinished: true,
    );

    expect(chunk.textDelta, 'Hello');
    expect(chunk.inputTokens, 100);
    expect(chunk.cachedTokens, 80);
    expect(chunk.cacheHitRate, 80.0);
    expect(chunk.isFinished, isTrue);
  });

  test('ChatMessage serialization toMap and deserialization fromMap', () {
    final msg = ChatMessage(
      id: 'msg-101',
      sessionId: 'session-101',
      role: MessageRole.assistant,
      content: 'Here is the response',
      thinkingContent: 'Internal monologue',
      inputTokens: 250,
      outputTokens: 750,
      totalTokens: 1000,
      cachedTokens: 100,
      cacheHitRate: 40.0,
      imagesBase64: ['base64imageA', 'base64imageB'],
    );

    final map = msg.toMap();
    expect(map['id'], 'msg-101');
    expect(map['role'], 'assistant');
    expect(map['content'], 'Here is the response');
    expect(map['thinkingContent'], 'Internal monologue');
    expect(map['totalTokens'], 1000);

    final restored = ChatMessage.fromMap(map);
    expect(restored.id, msg.id);
    expect(restored.role, msg.role);
    expect(restored.content, msg.content);
    expect(restored.thinkingContent, msg.thinkingContent);
    expect(restored.inputTokens, 250);
    expect(restored.outputTokens, 750);
    expect(restored.totalTokens, 1000);
    expect(restored.imagesBase64?.length, 2);
  });

  test('BackupService key derivation and inspection', () {
    final salt = Uint8List.fromList(List.generate(16, (i) => i * 7));
    final keyA = BackupService.deriveKey('myMasterPassword123', salt, iterations: 100);
    final keyB = BackupService.deriveKey('myMasterPassword123', salt, iterations: 100);
    final keyDifferent = BackupService.deriveKey('differentPassword', salt, iterations: 100);

    expect(keyA.length, 32);
    expect(keyA, equals(keyB));
    expect(keyA, isNot(equals(keyDifferent)));

    const sanitizedJson = '''{
      "version": 1,
      "app": "ChatLLM",
      "encrypted": false,
      "exported_at": "2026-09-13T11:00:00.000Z",
      "sessions": [{"id": "s1", "title": "Test Session"}],
      "messages": [{"id": "m1", "content": "Hello"}]
    }''';

    final inspectSanitized = BackupService.inspectBackup(sanitizedJson);
    expect(inspectSanitized.isEncrypted, isFalse);
    expect(inspectSanitized.sessionCount, 1);
    expect(inspectSanitized.messageCount, 1);

    const encryptedJson = '''{
      "version": 1,
      "app": "ChatLLM",
      "encrypted": true,
      "salt": "c2FsdA==",
      "iv": "aXY=",
      "ciphertext": "Y2lwaGVy",
      "auth_tag": "dGFn"
    }''';

    final inspectEncrypted = BackupService.inspectBackup(encryptedJson);
    expect(inspectEncrypted.isEncrypted, isTrue);
  });

  test('Decoupled file attachment regex delimiter extraction', () {
    const rawMessage = '''[ATTACHED FILE: report.pdf • 1.4 MB]
Summary of quarterly performance and metrics.
Line 2 of extracted report content.
[END ATTACHED FILE]

What are the key findings from this report?''';

    final docRegex = RegExp(
      r'\[ATTACHED FILE:\s*([^\n•\]]+?)(?:\s*•\s*([^\n\]]+))?\]\s*([\s\S]*?)\[END ATTACHED FILE\]',
      multiLine: true,
    );

    final matches = docRegex.allMatches(rawMessage).toList();
    expect(matches.length, 1);
    expect(matches.first.group(1)?.trim(), 'report.pdf');
    expect(matches.first.group(2)?.trim(), '1.4 MB');
    expect(matches.first.group(3)?.contains('Summary of quarterly performance'), isTrue);

    final cleanPrompt = rawMessage.replaceAll(docRegex, '').trim();
    expect(cleanPrompt, 'What are the key findings from this report?');
  });
}
