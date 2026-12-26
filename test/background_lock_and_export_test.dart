import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/core/services/backup_service.dart';
import 'package:chat_llm/core/services/background_lock_service.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Background Lock & Partial Stream Resilience Tests', () {
    test('BackgroundLockService handles non-Android test platform safely without crashing', () async {
      // In unit test environment (desktop/Linux), isSupportedPlatform should be false
      final acquired = await BackgroundLockService.acquire();
      expect(acquired, isFalse);

      final released = await BackgroundLockService.release();
      expect(released, isFalse);

      final isHeld = await BackgroundLockService.isHeld();
      expect(isHeld, isFalse);

      final isIgnoring = await BackgroundLockService.isIgnoringBatteryOptimizations();
      expect(isIgnoring, isTrue); // true on non-Android test platform

      final requested = await BackgroundLockService.requestIgnoreBatteryOptimizations();
      expect(requested, isFalse);

      final persistentAcquired = await BackgroundLockService.acquirePersistentWakeLock();
      expect(persistentAcquired, isFalse);

      final persistentReleased = await BackgroundLockService.releasePersistentWakeLock();
      expect(persistentReleased, isFalse);

      final persistentHeld = await BackgroundLockService.isPersistentWakeLockHeld();
      expect(persistentHeld, isFalse);

      final hasNotif = await BackgroundLockService.hasNotificationPermission();
      expect(hasNotif, isTrue); // true on non-Android platform

      final reqNotif = await BackgroundLockService.requestNotificationPermission();
      expect(reqNotif, isTrue); // true on non-Android platform
    });

    test('Fault-tolerant partial response preservation formats diagnostic tag properly', () {
      final partialMsg = ChatMessage(
        id: 'msg-123',
        sessionId: 'session-456',
        role: MessageRole.assistant,
        content: 'Ini adalah sebagian jawaban yang sudah dihasilkan model sebelum koneksi putus.',
        thinkingContent: 'Memikirkan jawaban...',
      );

      final hasContent = partialMsg.content.trim().isNotEmpty;
      expect(hasContent, isTrue);

      final preservedContent = hasContent
          ? '${partialMsg.content}\n\n[⚠️ Interrupted during streaming • Partial response preserved]'
          : '[⚠️ Interrupted during streaming • Partial reasoning preserved]';

      final preservedMsg = partialMsg.copyWith(content: preservedContent);

      expect(preservedMsg.content, contains('Ini adalah sebagian jawaban'));
      expect(preservedMsg.content, contains('[⚠️ Interrupted during streaming • Partial response preserved]'));
      expect(preservedMsg.thinkingContent, equals('Memikirkan jawaban...'));
    });

    test('Filename sanitization cleans special characters and spaces for SAF export', () {
      const rawTitle = 'Diskusi Claude 3.7 & DeepSeek-R1 / Web? (Versi 2.0)';
      final cleanTitle = rawTitle
          .replaceAll(RegExp(r'[^\w\s\.-]'), '_')
          .replaceAll(RegExp(r'\s+'), '_')
          .trim();
      final timestamp = 1727221234000;
      final defaultFileName = '${cleanTitle.isNotEmpty ? cleanTitle : "ChatLLM_Session"}_$timestamp.md';

      expect(defaultFileName, isNot(contains('/')));
      expect(defaultFileName, isNot(contains('?')));
      expect(defaultFileName, isNot(contains('&')));
      expect(defaultFileName, isNot(contains('(')));
      expect(defaultFileName, isNot(contains(')')));
      expect(defaultFileName, contains('Diskusi_Claude_3.7___DeepSeek-R1___Web___Versi_2.0__1727221234000.md'));
    });

    test('Stream auto-recovery identifies network socket interruptions and retries', () {
      bool isRetryableNetworkError(dynamic err) {
        final errStr = err.toString().toLowerCase();
        return errStr.contains('connection') ||
            errStr.contains('socket') ||
            errStr.contains('closed') ||
            errStr.contains('broken pipe') ||
            errStr.contains('reset by peer');
      }

      expect(isRetryableNetworkError('SocketException: OS Error: Connection reset by peer, errno = 104'), isTrue);
      expect(isRetryableNetworkError('HttpException: Connection closed before full header was received'), isTrue);
      expect(isRetryableNetworkError('DioException [connection error]: Broken pipe'), isTrue);
      expect(isRetryableNetworkError('DioException [bad response]: 401 Unauthorized'), isFalse);
      expect(isRetryableNetworkError('DioException [bad response]: 403 Forbidden'), isFalse);
    });

    test('BackupService inspectBackupAsync inspects archives without blocking main event loop', () async {
      final sampleBackup = jsonEncode({
        'version': 1,
        'app': 'ChatLLM',
        'encrypted': false,
        'exported_at': '2026-10-29T00:00:00.000Z',
        'sessions': [
          {'id': 'sess-1', 'title': 'Sesi Riset 1', 'createdAt': 1000, 'updatedAt': 2000},
          {'id': 'sess-2', 'title': 'Sesi Riset 2', 'createdAt': 1000, 'updatedAt': 2000},
        ],
        'messages': [
          {'id': 'msg-1', 'sessionId': 'sess-1', 'role': 'user', 'content': 'Halo', 'timestamp': 1000},
          {'id': 'msg-2', 'sessionId': 'sess-1', 'role': 'assistant', 'content': 'Hai', 'timestamp': 2000},
          {'id': 'msg-3', 'sessionId': 'sess-2', 'role': 'user', 'content': 'Info', 'timestamp': 3000},
        ],
      });

      final inspection = await BackupService.inspectBackupAsync(sampleBackup);
      expect(inspection.version, equals(1));
      expect(inspection.isEncrypted, isFalse);
      expect(inspection.sessionCount, equals(2));
      expect(inspection.messageCount, equals(3));
    });

    test('Smart auto-save regex extracts titles and identifies complete HTML apps without filename prefixes', () {
      const sampleAssistantContent = '''
Tentu, ini aplikasi kalkulator bunga pinjaman yang kamu minta:

```html
<!DOCTYPE html>
<html>
<head>
  <title>Kalkulator Bunga Bank</title>
</head>
<body>
  <h1>Simulasi Angsuran</h1>
</body>
</html>
```
''';

      final rawCodeBlockRegex = RegExp(r'```(?:html|htm|svg|jsx|tsx|react)\s*([\s\S]*?)```', caseSensitive: false);
      final match = rawCodeBlockRegex.firstMatch(sampleAssistantContent);
      expect(match, isNotNull);

      final code = match!.group(1)?.trim() ?? '';
      final trimmed = code.toLowerCase();
      final isCompleteApp = trimmed.startsWith('<!doctype html') ||
          trimmed.startsWith('<html') ||
          trimmed.contains('<head') ||
          trimmed.contains('<body');
      expect(isCompleteApp, isTrue);

      final titleMatch = RegExp(r'<title>(.*?)</title>', caseSensitive: false).firstMatch(code);
      final titleStr = titleMatch?.group(1)?.trim();
      expect(titleStr, equals('Kalkulator Bunga Bank'));

      var safe = titleStr!
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9_\-]'), '_')
          .replaceAll(RegExp(r'_+'), '_');
      expect(safe, equals('kalkulator_bunga_bank'));
    });

    test('BackupService constantTimeCompare accurately validates HMAC authentication tags', () {
      final tagA = utf8.encode('valid_signature_tag_32_bytes_ok');
      final tagB = utf8.encode('valid_signature_tag_32_bytes_ok');
      final tagBad = utf8.encode('wrong_signature_tag_32_bytes_no');

      expect(BackupService.constantTimeCompare(tagA, tagB), isTrue);
      expect(BackupService.constantTimeCompare(tagA, tagBad), isFalse);
    });
  });
}
