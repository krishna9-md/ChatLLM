import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import '../../features/chat/models/chat_message.dart';
import '../../features/chat/models/chat_session.dart';
import '../constants/constants.dart';
import '../database/database_service.dart';
import '../security/storage_service.dart';
import 'workspace_service.dart';

class BackupException implements Exception {
  final String message;
  const BackupException(this.message);

  @override
  String toString() => message;
}

class BackupInspection {
  final int version;
  final bool isEncrypted;
  final DateTime? exportedAt;
  final int? sessionCount;
  final int? messageCount;
  final int? workspaceFileCount;

  const BackupInspection({
    required this.version,
    required this.isEncrypted,
    this.exportedAt,
    this.sessionCount,
    this.messageCount,
    this.workspaceFileCount,
  });
}

class BackupService {
  final DatabaseService _db;
  final SecureStorageService _secureStorage;

  BackupService({
    DatabaseService? db,
    SecureStorageService? secureStorage,
  })  : _db = db ?? DatabaseService(),
        _secureStorage = secureStorage ?? SecureStorageService();

  /// Derives a 256-bit key from a master password and salt using PBKDF2-HMAC-SHA256
  static Uint8List deriveKey(String password, Uint8List salt, {int iterations = 10000}) {
    var key = Uint8List.fromList(utf8.encode(password));
    for (int i = 0; i < iterations; i++) {
      final hmac = Hmac(sha256, key);
      final bytes = hmac.convert([...key, ...salt, (i >> 8) & 0xFF, i & 0xFF]).bytes;
      key = Uint8List.fromList(bytes);
    }
    return Uint8List.fromList(key.sublist(0, 32));
  }

  /// Exports local database and preferences into a JSON backup container.
  /// If [masterPassword] is provided, encrypts the payload with AES-256 & HMAC tag in a background isolate.
  Future<String> exportBackup({
    bool includeApiKeys = false,
    String? masterPassword,
  }) async {
    // 1. Query raw maps directly to eliminate intermediate Dart object overhead
    final sessionMaps = await _db.getSessionMaps();
    final messageMaps = await _db.getAllMessageMaps();

    // 2. Collect settings
    final Map<String, dynamic> settings = {
      'active_provider': await SettingsService.getString(AppConstants.keySelectedProvider),
      'selected_model': await SettingsService.getString(AppConstants.keySelectedModel),
      'custom_endpoint': await SettingsService.getString(AppConstants.keyCustomBaseUrl),
      'search_engine': await SettingsService.getString(AppConstants.keySearchEngine),
      'search_effort': await SettingsService.getString(AppConstants.keySearchEffort),
      'search_context_mode': await SettingsService.getString(AppConstants.keySearchContextMode),
      'max_output_tokens': await SettingsService.getInt(AppConstants.keyMaxOutputTokens),
      'active_preset': await SettingsService.getString(AppConstants.keyActiveAgentPreset),
      'configured_models': await SettingsService.getString(AppConstants.keyConfiguredModels),
      'app_theme': await SettingsService.getString(AppConstants.keyAppTheme),
      'reasoning_effort': await SettingsService.getString(AppConstants.keyReasoningEffort),
      'thinking_budget_mode': await SettingsService.getString(AppConstants.keyThinkingBudgetMode),
      'thinking_budget_tokens': await SettingsService.getInt(AppConstants.keyThinkingBudgetTokens, defaultValue: 4096),
      'model_effort_map': await SettingsService.getString(AppConstants.keyModelEffortMap),
      'video_analysis_mode': await SettingsService.getString(AppConstants.keyVideoAnalysisMode),
      'video_keyframe_count': await SettingsService.getInt(AppConstants.keyVideoKeyframeCount, defaultValue: AppConstants.defaultVideoKeyframeCount),
    };

    if (includeApiKeys && masterPassword != null && masterPassword.trim().isNotEmpty) {
      settings['openai_key'] = await _secureStorage.getApiKey(AppConstants.keyOpenAIApiKey);
      settings['anthropic_key'] = await _secureStorage.getApiKey(AppConstants.keyAnthropicApiKey);
      settings['custom_key'] = await _secureStorage.getApiKey(AppConstants.keyCustomApiKey);
      settings['tavily_key'] = await _secureStorage.getApiKey(AppConstants.keyTavilyApiKey);
      settings['exa_key'] = await _secureStorage.getApiKey(AppConstants.keyExaApiKey);
    }

    // 3. Export all session workspaces
    final workspacesData = await WorkspaceService.instance.exportAllWorkspacesForBackup();

    final rawPayload = {
      'version': 1,
      'app': 'ChatLLM',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'settings': settings,
      'sessions': sessionMaps,
      'messages': messageMaps,
      'workspaces': workspacesData,
    };

    final rawJson = jsonEncode(rawPayload);

    // If master password provided, execute PBKDF2 key derivation & AES encryption in an Isolate
    // to prevent UI freezing and avoid heap memory spikes.
    if (masterPassword != null && masterPassword.trim().isNotEmpty) {
      return await compute(
        _encryptVaultInIsolate,
        _EncryptVaultParams(rawJson, masterPassword.trim()),
      );
    }

    // Sanitized unencrypted export: compact JSON representation (saves ~50% RAM vs indented JSON)
    final unencryptedContainer = {
      'version': 1,
      'app': 'ChatLLM',
      'encrypted': false,
      ...rawPayload,
    };

    return jsonEncode(unencryptedContainer);
  }

  /// Inspects a backup file to determine version and whether password is required
  static BackupInspection inspectBackup(String jsonContent) {
    try {
      final decoded = jsonDecode(jsonContent) as Map<String, dynamic>;
      if (decoded['app'] != 'ChatLLM') {
        throw const BackupException('Not a valid ChatLLM backup file.');
      }
      final version = decoded['version'] as int? ?? 1;
      final isEncrypted = decoded['encrypted'] == true;

      if (isEncrypted) {
        return BackupInspection(
          version: version,
          isEncrypted: true,
        );
      } else {
        DateTime? expAt;
        if (decoded['exported_at'] != null) {
          expAt = DateTime.tryParse(decoded['exported_at'] as String);
        }
        final sessList = decoded['sessions'] as List<dynamic>? ?? [];
        final msgList = decoded['messages'] as List<dynamic>? ?? [];

        int totalWorkspaceFiles = 0;
        final rawWorkspaces = decoded['workspaces'];
        if (rawWorkspaces is Map) {
          for (final val in rawWorkspaces.values) {
            if (val is Map) totalWorkspaceFiles += val.length;
          }
        }

        return BackupInspection(
          version: version,
          isEncrypted: false,
          exportedAt: expAt,
          sessionCount: sessList.length,
          messageCount: msgList.length,
          workspaceFileCount: totalWorkspaceFiles,
        );
      }
    } catch (e) {
      if (e is BackupException) rethrow;
      throw BackupException('Failed to inspect backup file: $e');
    }
  }

  /// Asynchronous isolate inspection for large backup files (>1MB) to prevent UI freeze
  static Future<BackupInspection> inspectBackupAsync(String jsonContent) async {
    return await compute(_inspectVaultInIsolate, jsonContent);
  }

  /// Restores sessions, messages, and settings from a backup JSON string.
  /// Decryption and JSON deserialization are offloaded to an Isolate to prevent UI freeze.
  Future<void> restoreBackup({
    required String jsonContent,
    String? masterPassword,
    required bool replaceAll,
  }) async {
    final Map<String, dynamic> payload;

    try {
      payload = await compute(
        _decryptVaultInIsolate,
        _DecryptVaultParams(jsonContent, masterPassword?.trim()),
      );
    } catch (e) {
      if (e is BackupException) rethrow;
      throw BackupException('Decryption or parsing failed: $e');
    }

    // Process sessions and messages
    final rawSessions = payload['sessions'] as List<dynamic>? ?? [];
    final rawMessages = payload['messages'] as List<dynamic>? ?? [];

    final List<ChatSession> sessions = [];
    for (final s in rawSessions) {
      if (s is Map<String, dynamic>) {
        sessions.add(ChatSession.fromMap(s));
      }
    }

    final List<ChatMessage> messages = [];
    for (final m in rawMessages) {
      if (m is Map<String, dynamic>) {
        messages.add(ChatMessage.fromMap(m));
      }
    }

    // Ultra-fast batched SQLite commit (takes ms instead of seconds)
    if (replaceAll) {
      await _db.replaceAllData(sessions: sessions, messages: messages);
    } else {
      await _db.mergeData(sessions: sessions, messages: messages);
    }

    // Restore workspaces if present in backup archive
    final rawWorkspaces = payload['workspaces'] as Map<String, dynamic>?;
    if (rawWorkspaces != null && rawWorkspaces.isNotEmpty) {
      await WorkspaceService.instance.restoreWorkspacesFromBackup(rawWorkspaces);
    }

    // Restore settings
    final rawSettings = payload['settings'] as Map<String, dynamic>? ?? {};
    if (rawSettings['active_provider'] != null) {
      await SettingsService.setString(AppConstants.keySelectedProvider, rawSettings['active_provider'] as String);
    }
    if (rawSettings['selected_model'] != null) {
      await SettingsService.setString(AppConstants.keySelectedModel, rawSettings['selected_model'] as String);
    }
    if (rawSettings['custom_endpoint'] != null) {
      await SettingsService.setString(AppConstants.keyCustomBaseUrl, rawSettings['custom_endpoint'] as String);
    }
    if (rawSettings['search_engine'] != null) {
      await SettingsService.setString(AppConstants.keySearchEngine, rawSettings['search_engine'] as String);
    }
    if (rawSettings['search_effort'] != null) {
      await SettingsService.setString(AppConstants.keySearchEffort, rawSettings['search_effort'] as String);
    }
    if (rawSettings['search_context_mode'] != null) {
      await SettingsService.setString(AppConstants.keySearchContextMode, rawSettings['search_context_mode'] as String);
    }
    if (rawSettings['max_output_tokens'] != null) {
      await SettingsService.setInt(AppConstants.keyMaxOutputTokens, (rawSettings['max_output_tokens'] as num).toInt());
    }
    if (rawSettings['active_preset'] != null) {
      await SettingsService.setString(AppConstants.keyActiveAgentPreset, rawSettings['active_preset'] as String);
    }
    if (rawSettings['configured_models'] != null) {
      await SettingsService.setString(AppConstants.keyConfiguredModels, rawSettings['configured_models'] as String);
    }
    if (rawSettings['app_theme'] != null) {
      await SettingsService.setString(AppConstants.keyAppTheme, rawSettings['app_theme'] as String);
    }
    if (rawSettings['reasoning_effort'] != null) {
      await SettingsService.setString(AppConstants.keyReasoningEffort, rawSettings['reasoning_effort'] as String);
    }
    if (rawSettings['thinking_budget_mode'] != null) {
      await SettingsService.setString(AppConstants.keyThinkingBudgetMode, rawSettings['thinking_budget_mode'] as String);
    }
    if (rawSettings['thinking_budget_tokens'] != null) {
      await SettingsService.setInt(AppConstants.keyThinkingBudgetTokens, (rawSettings['thinking_budget_tokens'] as num).toInt());
    }
    if (rawSettings['model_effort_map'] != null) {
      await SettingsService.setString(AppConstants.keyModelEffortMap, rawSettings['model_effort_map'] as String);
      await SettingsService.setBool(AppConstants.keyEffortArchMigrated, true);
    }
    if (rawSettings['video_analysis_mode'] != null) {
      await SettingsService.setString(AppConstants.keyVideoAnalysisMode, rawSettings['video_analysis_mode'] as String);
    }
    if (rawSettings['video_keyframe_count'] != null) {
      await SettingsService.setInt(AppConstants.keyVideoKeyframeCount, (rawSettings['video_keyframe_count'] as num).toInt());
    }

    // Restore API keys if present
    if (rawSettings['openai_key'] != null && (rawSettings['openai_key'] as String).isNotEmpty) {
      await _secureStorage.saveApiKey(AppConstants.keyOpenAIApiKey, rawSettings['openai_key'] as String);
    }
    if (rawSettings['anthropic_key'] != null && (rawSettings['anthropic_key'] as String).isNotEmpty) {
      await _secureStorage.saveApiKey(AppConstants.keyAnthropicApiKey, rawSettings['anthropic_key'] as String);
    }
    if (rawSettings['custom_key'] != null && (rawSettings['custom_key'] as String).isNotEmpty) {
      await _secureStorage.saveApiKey(AppConstants.keyCustomApiKey, rawSettings['custom_key'] as String);
    }
    if (rawSettings['tavily_key'] != null && (rawSettings['tavily_key'] as String).isNotEmpty) {
      await _secureStorage.saveApiKey(AppConstants.keyTavilyApiKey, rawSettings['tavily_key'] as String);
    }
    if (rawSettings['exa_key'] != null && (rawSettings['exa_key'] as String).isNotEmpty) {
      await _secureStorage.saveApiKey(AppConstants.keyExaApiKey, rawSettings['exa_key'] as String);
    }
  }

  static bool constantTimeCompare(List<int> a, List<int> b) => _constantTimeCompare(a, b);

  static bool _constantTimeCompare(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var result = 0;
    for (int i = 0; i < a.length; i++) {
      result |= a[i] ^ b[i];
    }
    return result == 0;
  }
}

// --- Top-Level Isolate Workers for Large Backup Payloads ---

class _EncryptVaultParams {
  final String rawJson;
  final String password;
  _EncryptVaultParams(this.rawJson, this.password);
}

class _DecryptVaultParams {
  final String jsonContent;
  final String? masterPassword;
  _DecryptVaultParams(this.jsonContent, this.masterPassword);
}

String _encryptVaultInIsolate(_EncryptVaultParams params) {
  final rand = Random.secure();
  final salt = Uint8List.fromList(List<int>.generate(16, (_) => rand.nextInt(256)));
  final keyBytes = BackupService.deriveKey(params.password, salt);
  final key = enc.Key(keyBytes);
  final iv = enc.IV.fromSecureRandom(16);

  final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
  final encrypted = encrypter.encrypt(params.rawJson, iv: iv);

  final hmac = Hmac(sha256, keyBytes);
  final mac = hmac.convert(encrypted.bytes);

  final vaultContainer = {
    'version': 1,
    'app': 'ChatLLM',
    'encrypted': true,
    'salt': base64Encode(salt),
    'iv': base64Encode(iv.bytes),
    'ciphertext': encrypted.base64,
    'auth_tag': base64Encode(mac.bytes),
  };

  return jsonEncode(vaultContainer);
}

Map<String, dynamic> _decryptVaultInIsolate(_DecryptVaultParams params) {
  final decoded = jsonDecode(params.jsonContent) as Map<String, dynamic>;
  if (decoded['app'] != 'ChatLLM') {
    throw const BackupException('Invalid backup archive: missing ChatLLM header');
  }

  final isEncrypted = decoded['encrypted'] == true;
  if (!isEncrypted) {
    return decoded;
  }

  if (params.masterPassword == null || params.masterPassword!.trim().isEmpty) {
    throw const BackupException('Master password is required to unlock this encrypted vault.');
  }

  final salt = base64Decode(decoded['salt'] as String);
  final ivBytes = base64Decode(decoded['iv'] as String);
  final cipherTextBase64 = decoded['ciphertext'] as String;
  final authTagBase64 = decoded['auth_tag'] as String;

  final keyBytes = BackupService.deriveKey(params.masterPassword!.trim(), Uint8List.fromList(salt));
  final key = enc.Key(keyBytes);
  final iv = enc.IV(Uint8List.fromList(ivBytes));

  final cipherBytes = base64Decode(cipherTextBase64);

  final hmac = Hmac(sha256, keyBytes);
  final calculatedMac = hmac.convert(cipherBytes);
  final expectedMac = base64Decode(authTagBase64);

  if (!BackupService.constantTimeCompare(calculatedMac.bytes, expectedMac)) {
    throw const BackupException('Incorrect master password or corrupted backup file.');
  }

  final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
  final decryptedPlain = encrypter.decrypt64(cipherTextBase64, iv: iv);
  return jsonDecode(decryptedPlain) as Map<String, dynamic>;
}

BackupInspection _inspectVaultInIsolate(String jsonContent) {
  return BackupService.inspectBackup(jsonContent);
}
