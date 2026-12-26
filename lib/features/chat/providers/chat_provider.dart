import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/constants.dart';
import '../../../core/database/database_service.dart';
import '../../../core/security/storage_service.dart';
import '../../../core/services/background_lock_service.dart';
import '../../../core/services/document_service.dart';
import '../../../core/services/thinking_transform.dart';
import '../../../core/services/video_processor_service.dart';
import '../../agents/models/agent_preset.dart';
import '../../providers/adapters/anthropic_adapter.dart';
import '../../providers/adapters/base_llm_adapter.dart';
import '../../providers/adapters/openai_adapter.dart';
import '../../tools/agent_tool.dart';
import '../../tools/code_interpreter_tool.dart';
import '../../../core/services/workspace_service.dart';
import '../../tools/workspace_tools.dart';
import '../../tools/web_fetch_tool.dart';
import '../../tools/web_search_tool.dart';
import '../models/chat_message.dart';
import '../models/chat_session.dart';

class ChatState {
  final List<ChatSession> sessions;
  final ChatSession? currentSession;
  final List<ChatMessage> messages;
  final bool isLoading;
  final String? statusText;
  final String? error;
  final AgentPreset activePreset;
  final String activeSearchEngine; // 'tavily', 'exa', 'ddg'
  final String activeModel;
  final List<String> configuredModels;
  final int totalEstimatedTokens;
  final int contextWindowLimit;
  final int? lastInputTokens;
  final int? lastOutputTokens;
  final double? lastCacheHitRate;
  final bool isDeepResearchMode;
  final bool isShoppingMode;
  final int workspaceFilesCount;
  final String activeEffort; // 'default', 'none', 'adaptive', 'low', 'medium', 'high', 'xhigh', 'max'
  final String activeThinkingMode; // 'auto', 'adaptive', 'manual'
  final int activeThinkingBudget;

  int get anchoredCount => messages.where((m) => m.isAnchored).length;

  ChatState({
    this.sessions = const [],
    this.currentSession,
    this.messages = const [],
    this.isLoading = false,
    this.statusText,
    this.error,
    AgentPreset? activePreset,
    this.activeSearchEngine = 'ddg',
    String? activeModel,
    this.configuredModels = const [],
    this.totalEstimatedTokens = 0,
    this.contextWindowLimit = 128000,
    this.lastInputTokens,
    this.lastOutputTokens,
    this.lastCacheHitRate,
    this.isDeepResearchMode = false,
    this.isShoppingMode = false,
    this.workspaceFilesCount = 0,
    this.activeEffort = AppConstants.defaultReasoningEffort,
    this.activeThinkingMode = AppConstants.defaultThinkingBudgetMode,
    this.activeThinkingBudget = 4096,
  })  : activePreset = activePreset ?? AgentPreset.defaultPresets.first,
        activeModel = activeModel ?? '';

  ChatState copyWith({
    List<ChatSession>? sessions,
    ChatSession? currentSession,
    List<ChatMessage>? messages,
    bool? isLoading,
    String? statusText,
    String? error,
    AgentPreset? activePreset,
    String? activeSearchEngine,
    String? activeModel,
    List<String>? configuredModels,
    int? totalEstimatedTokens,
    int? contextWindowLimit,
    int? lastInputTokens,
    int? lastOutputTokens,
    double? lastCacheHitRate,
    bool? isDeepResearchMode,
    bool? isShoppingMode,
    int? workspaceFilesCount,
    String? activeEffort,
    String? activeThinkingMode,
    int? activeThinkingBudget,
  }) {
    return ChatState(
      sessions: sessions ?? this.sessions,
      currentSession: currentSession ?? this.currentSession,
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      statusText: statusText,
      error: error,
      activePreset: activePreset ?? this.activePreset,
      activeSearchEngine: activeSearchEngine ?? this.activeSearchEngine,
      activeModel: activeModel ?? this.activeModel,
      configuredModels: configuredModels ?? this.configuredModels,
      totalEstimatedTokens: totalEstimatedTokens ?? this.totalEstimatedTokens,
      contextWindowLimit: contextWindowLimit ?? this.contextWindowLimit,
      lastInputTokens: lastInputTokens ?? this.lastInputTokens,
      lastOutputTokens: lastOutputTokens ?? this.lastOutputTokens,
      lastCacheHitRate: lastCacheHitRate ?? this.lastCacheHitRate,
      isDeepResearchMode: isDeepResearchMode ?? this.isDeepResearchMode,
      isShoppingMode: isShoppingMode ?? this.isShoppingMode,
      workspaceFilesCount: workspaceFilesCount ?? this.workspaceFilesCount,
      activeEffort: activeEffort ?? this.activeEffort,
      activeThinkingMode: activeThinkingMode ?? this.activeThinkingMode,
      activeThinkingBudget: activeThinkingBudget ?? this.activeThinkingBudget,
    );
  }
}

final chatProvider = StateNotifierProvider<ChatNotifier, ChatState>((ref) {
  return ChatNotifier();
});

class ChatNotifier extends StateNotifier<ChatState> {
  ChatNotifier() : super(ChatState()) {
    _initialize();
  }

  final DatabaseService _db = DatabaseService();
  final SecureStorageService _secureStorage = SecureStorageService();
  CancelToken? _currentCancelToken;

  List<ChatMessage> _getEffectiveMessages(List<ChatMessage> messages) {
    final lastCheckpointIdx = messages.lastIndexWhere((m) => m.isCompactedCheckpoint);
    if (lastCheckpointIdx == -1) return messages;
    return messages.sublist(lastCheckpointIdx);
  }

  List<ChatMessage> _getEffectiveHistoryForAdapter(List<ChatMessage> messages) {
    final lastCheckpointIdx = messages.lastIndexWhere((m) => m.isCompactedCheckpoint);
    if (lastCheckpointIdx == -1) return messages;

    final sublist = messages.sublist(lastCheckpointIdx);
    return sublist.map((m) {
      if (m.isCompactedCheckpoint) {
        return m.copyWith(
          content:
              '[RINGKASAN KONTEKS PERCAKAPAN SEBELUMNYA]\n${m.checkpointSummary}\n[AKHIR RINGKASAN]\nLanjutkan percakapan dengan santai, cerdas, dan alami berdasarkan konteks obrolan di atas.',
        );
      }
      return m;
    }).toList();
  }

  int _calculateTokens(List<ChatMessage> messages) {
    final effective = _getEffectiveMessages(messages);
    int charCount = 0;
    for (final m in effective) {
      charCount += m.content.length;
      if (m.thinkingContent != null) {
        charCount += m.thinkingContent!.length;
      }
      if (m.imagesBase64 != null) {
        charCount += m.imagesBase64!.length * 1000;
      }
      if (m.role == MessageRole.user && m.content.contains('type="video"')) {
        final videos = VideoProcessorService.extractVideoMetaFromContent(m.content);
        for (final v in videos) {
          if (v.mode == 'native' && v.durationMs > 0) {
            // Native video streams consume roughly ~260 tokens per second
            charCount += ((v.durationMs / 1000.0) * 260 * 3.8).ceil();
          } else {
            final count = v.frameCount > 0 ? v.frameCount : 8;
            charCount += count * 1000;
          }
        }
      }
    }
    return (charCount / 3.8).ceil();
  }

  Future<void> _initialize() async {
    try {
      final sessions = await _db.getSessions();
      final savedPresetId = await SettingsService.getString(AppConstants.keyActiveAgentPreset);
      final preset = savedPresetId != null ? AgentPreset.getById(savedPresetId) : AgentPreset.defaultPresets.first;
      final contextLimit = await SettingsService.getInt(AppConstants.keyContextWindowTokens, defaultValue: 128000);
      final resolvedEngine = await _resolveActiveEngine();
      final configuredModels = await SettingsService.getConfiguredModels();
      final savedModel = await SettingsService.getString(AppConstants.keySelectedModel) ??
          (configuredModels.isNotEmpty ? configuredModels.first : '');
      final effortProfile = await SettingsService.getEffortProfileForModel(savedModel);

      if (sessions.isEmpty) {
        final newSession = ChatSession(
          id: const Uuid().v4(),
          title: 'New Chat',
          agentPresetId: preset.id,
        );
        await _db.saveSession(newSession);
        state = state.copyWith(
          sessions: [newSession],
          currentSession: newSession,
          messages: [],
          activePreset: preset,
          activeSearchEngine: resolvedEngine,
          activeModel: savedModel,
          configuredModels: configuredModels,
          totalEstimatedTokens: 0,
          contextWindowLimit: contextLimit,
          activeEffort: effortProfile.effort,
          activeThinkingMode: effortProfile.thinkingMode,
          activeThinkingBudget: effortProfile.budgetTokens,
        );
      } else {
        final activeSession = sessions.first;
        final messages = await _db.getMessagesForSession(activeSession.id);
        await DocumentService.restoreAttachmentsFromMessages(messages);

        double? lastHitRate;
        int? lastInTok;
        int? lastOutTok;
        for (final m in messages.reversed) {
          if (m.role == MessageRole.assistant) {
            lastHitRate = m.cacheHitRate;
            lastInTok = m.inputTokens;
            lastOutTok = m.outputTokens;
            break;
          }
        }

        state = state.copyWith(
          sessions: sessions,
          currentSession: activeSession,
          messages: messages,
          activePreset: preset,
          activeSearchEngine: resolvedEngine,
          activeModel: savedModel,
          configuredModels: configuredModels,
          totalEstimatedTokens: _calculateTokens(messages),
          contextWindowLimit: contextLimit,
          lastCacheHitRate: lastHitRate,
          lastInputTokens: lastInTok,
          lastOutputTokens: lastOutTok,
          activeEffort: effortProfile.effort,
          activeThinkingMode: effortProfile.thinkingMode,
          activeThinkingBudget: effortProfile.budgetTokens,
        );
        await refreshWorkspaceFilesCount(activeSession.id);
      }
    } catch (e) {
      state = state.copyWith(error: 'Failed to initialize session database: $e');
    }
  }

  Future<void> refreshWorkspaceFilesCount([String? sessionId]) async {
    final targetId = sessionId ?? state.currentSession?.id;
    if (targetId == null) {
      state = state.copyWith(workspaceFilesCount: 0);
      return;
    }
    try {
      final files = await WorkspaceService.instance.listFiles(targetId);
      state = state.copyWith(workspaceFilesCount: files.length);
    } catch (_) {
      state = state.copyWith(workspaceFilesCount: 0);
    }
  }

  Future<void> _autoSaveArtifactsToWorkspace(String sessionId, String content) async {
    try {
      final artifactRegex = RegExp(
        r'<(?:antArtifact|artifact)\s+([^>]*?)>([\s\S]*?)(?:<\/(?:antArtifact|artifact)>|$)',
        caseSensitive: false,
      );
      final matches = artifactRegex.allMatches(content);
      for (final m in matches) {
        final attrs = m.group(1) ?? '';
        final titleMatch = RegExp(r'title="([^"]*)"', caseSensitive: false).firstMatch(attrs);
        final title = titleMatch?.group(1)?.trim();
        final body = m.group(2)?.trim() ?? '';
        if (title != null && title.isNotEmpty && body.isNotEmpty) {
          await WorkspaceService.instance.saveFile(sessionId, title, body);
        }
      }

      final fencedRegex = RegExp(r'```[a-zA-Z0-9_\-]+:([a-zA-Z0-9_\-\.\/]+)\s*([\s\S]*?)```');
      for (final fm in fencedRegex.allMatches(content)) {
        final filename = fm.group(1)?.trim();
        final code = fm.group(2)?.trim();
        if (filename != null && filename.isNotEmpty && code != null && code.isNotEmpty) {
          await WorkspaceService.instance.saveFile(sessionId, filename, code);
        }
      }

      // Smart Auto-Save: Capture standalone HTML/SVG/JSX code blocks even if model forgot filename prefix
      final rawCodeBlockRegex = RegExp(r'```(?:html|htm|svg|jsx|tsx|react)\s*([\s\S]*?)```', caseSensitive: false);
      for (final cm in rawCodeBlockRegex.allMatches(content)) {
        final code = cm.group(1)?.trim() ?? '';
        final trimmed = code.toLowerCase();
        final isCompleteApp = trimmed.startsWith('<!doctype html') ||
            trimmed.startsWith('<html') ||
            trimmed.contains('<head') ||
            trimmed.contains('<body') ||
            trimmed.startsWith('<svg') ||
            trimmed.contains('function app') ||
            trimmed.contains('export default function');

        if (isCompleteApp && code.length > 50) {
          final titleMatch = RegExp(r'<title>(.*?)</title>', caseSensitive: false).firstMatch(code);
          var titleStr = titleMatch?.group(1)?.trim();
          String filename;
          if (titleStr != null && titleStr.isNotEmpty) {
            var safe = titleStr
                .toLowerCase()
                .replaceAll(RegExp(r'[^a-z0-9_\-]'), '_')
                .replaceAll(RegExp(r'_+'), '_');
            if (safe.startsWith('_')) safe = safe.substring(1);
            if (safe.endsWith('_')) safe = safe.substring(0, safe.length - 1);
            final ext = trimmed.startsWith('<svg') ? 'svg' : (trimmed.contains('function app') ? 'jsx' : 'html');
            filename = safe.isEmpty ? 'app.$ext' : '$safe.$ext';
          } else {
            final ext = trimmed.startsWith('<svg') ? 'svg' : (trimmed.contains('function app') ? 'jsx' : 'html');
            filename = 'index.$ext';
          }
          await WorkspaceService.instance.saveFile(sessionId, filename, code);
        }
      }

      await refreshWorkspaceFilesCount(sessionId);
    } catch (_) {}
  }

  Future<String> _resolveActiveEngine() async {
    final searchEnginePref = await SettingsService.getString(AppConstants.keySearchEngine) ?? AppConstants.defaultSearchEngine;
    final tavilyKey = await _secureStorage.getApiKey(AppConstants.keyTavilyApiKey);
    final exaKey = await _secureStorage.getApiKey(AppConstants.keyExaApiKey);

    if (searchEnginePref == 'exa') {
      if (exaKey != null && exaKey.isNotEmpty) {
        return 'exa';
      }
      return 'exa (set key)';
    } else {
      if (tavilyKey != null && tavilyKey.isNotEmpty) {
        return 'tavily';
      }
      return 'tavily (set key)';
    }
  }

  Future<void> _incrementExaCount() async {
    final now = DateTime.now();
    final monthKey = '${now.year}-${now.month}';
    final savedMonth = await SettingsService.getString(AppConstants.keyExaCountMonth);
    int count = await SettingsService.getInt(AppConstants.keyExaRequestCount, defaultValue: 0);
    if (savedMonth != monthKey) {
      count = 1;
      await SettingsService.setString(AppConstants.keyExaCountMonth, monthKey);
    } else {
      count++;
    }
    await SettingsService.setInt(AppConstants.keyExaRequestCount, count);
  }

  Future<int> getExaCount() async {
    final now = DateTime.now();
    final monthKey = '${now.year}-${now.month}';
    final savedMonth = await SettingsService.getString(AppConstants.keyExaCountMonth);
    if (savedMonth != monthKey) {
      return 0;
    }
    return await SettingsService.getInt(AppConstants.keyExaRequestCount, defaultValue: 0);
  }

  Future<void> updateSearchEngine(String engine) async {
    await SettingsService.setString(AppConstants.keySearchEngine, engine);
    final resolved = await _resolveActiveEngine();
    state = state.copyWith(activeSearchEngine: resolved);
  }

  Future<void> refreshSearchEngine() async {
    final resolved = await _resolveActiveEngine();
    state = state.copyWith(activeSearchEngine: resolved);
  }

  Future<void> searchSessions(String query) async {
    final results = await _db.getSessions(searchQuery: query);
    state = state.copyWith(sessions: results);
  }

  Future<void> createNewSession({AgentPreset? preset}) async {
    DocumentService.activeAttachedFiles.clear();
    HeadlessJsEngine.instance.invalidateFiles();
    final usePreset = preset ?? state.activePreset;
    final contextLimit = await SettingsService.getInt(AppConstants.keyContextWindowTokens, defaultValue: 128000);
    final newSession = ChatSession(
      id: const Uuid().v4(),
      title: 'New Chat',
      agentPresetId: usePreset.id,
    );

    await _db.saveSession(newSession);
    final updatedSessions = [newSession, ...state.sessions];
    state = state.copyWith(
      sessions: updatedSessions,
      currentSession: newSession,
      messages: [],
      activePreset: usePreset,
      totalEstimatedTokens: 0,
      contextWindowLimit: contextLimit,
      lastCacheHitRate: null,
      lastInputTokens: null,
      lastOutputTokens: null,
      error: null,
      statusText: null,
      isLoading: false,
      workspaceFilesCount: 0,
    );
  }

  Future<void> switchSession(String sessionId) async {
    if (state.currentSession?.id == sessionId) return;

    try {
      ChatSession? targetSession;
      try {
        targetSession = state.sessions.firstWhere((s) => s.id == sessionId);
      } catch (_) {
        targetSession = await _db.getSession(sessionId);
      }

      if (targetSession == null) return;

      final messages = await _db.getMessagesForSession(sessionId);
      await DocumentService.restoreAttachmentsFromMessages(messages);
      final contextLimit = await SettingsService.getInt(AppConstants.keyContextWindowTokens, defaultValue: 128000);
      AgentPreset preset = state.activePreset;
      if (targetSession.agentPresetId != null) {
        preset = AgentPreset.getById(targetSession.agentPresetId!);
      }

      double? lastHitRate;
      int? lastInTok;
      int? lastOutTok;
      for (final m in messages.reversed) {
        if (m.role == MessageRole.assistant) {
          lastHitRate = m.cacheHitRate;
          lastInTok = m.inputTokens;
          lastOutTok = m.outputTokens;
          break;
        }
      }

      // Refresh full sessions list if target wasn't in memory
      var sessionsList = state.sessions;
      if (!sessionsList.any((s) => s.id == sessionId)) {
        sessionsList = await _db.getSessions();
      }

      state = state.copyWith(
        sessions: sessionsList,
        currentSession: targetSession,
        messages: messages,
        activePreset: preset,
        totalEstimatedTokens: _calculateTokens(messages),
        contextWindowLimit: contextLimit,
        lastCacheHitRate: lastHitRate,
        lastInputTokens: lastInTok,
        lastOutputTokens: lastOutTok,
        error: null,
        statusText: null,
        isLoading: false,
      );
      await refreshWorkspaceFilesCount(sessionId);
    } catch (e) {
      state = state.copyWith(error: 'Failed to switch session: $e');
    }
  }

  Future<void> deleteSession(String sessionId) async {
    await _db.deleteSession(sessionId);
    await WorkspaceService.instance.deleteWorkspace(sessionId);
    final all = await _db.getSessions();

    if (all.isEmpty) {
      DocumentService.activeAttachedFiles.clear();
      HeadlessJsEngine.instance.invalidateFiles();
      await createNewSession();
    } else {
      final nextSession = all.first;
      final messages = await _db.getMessagesForSession(nextSession.id);
      await DocumentService.restoreAttachmentsFromMessages(messages);
      HeadlessJsEngine.instance.invalidateFiles();
      state = state.copyWith(
        sessions: all,
        currentSession: nextSession,
        messages: messages,
      );
      await refreshWorkspaceFilesCount(nextSession.id);
    }
  }

  /// Clones the current or target session into a fresh branch session.
  /// If [upToMessageId] is provided, only messages up to that point are copied.
  Future<ChatSession?> forkSession({String? sourceSessionId, String? upToMessageId}) async {
    final targetSourceId = sourceSessionId ?? state.currentSession?.id;
    if (targetSourceId == null) return null;

    try {
      state = state.copyWith(isLoading: true, statusText: 'Forking session...');
      final forkedSession = await _db.forkSession(targetSourceId, upToMessageId: upToMessageId);
      await WorkspaceService.instance.copyWorkspace(targetSourceId, forkedSession.id);
      final forkedMessages = await _db.getMessagesForSession(forkedSession.id);
      await DocumentService.restoreAttachmentsFromMessages(forkedMessages);
      final allSessions = await _db.getSessions();

      final contextLimit = await SettingsService.getInt(AppConstants.keyContextWindowTokens, defaultValue: 128000);
      AgentPreset preset = state.activePreset;
      if (forkedSession.agentPresetId != null) {
        preset = AgentPreset.getById(forkedSession.agentPresetId!);
      }

      double? lastHitRate;
      int? lastInTok;
      int? lastOutTok;
      for (final m in forkedMessages.reversed) {
        if (m.role == MessageRole.assistant) {
          lastHitRate = m.cacheHitRate;
          lastInTok = m.inputTokens;
          lastOutTok = m.outputTokens;
          break;
        }
      }

      state = state.copyWith(
        sessions: allSessions,
        currentSession: forkedSession,
        messages: forkedMessages,
        activePreset: preset,
        totalEstimatedTokens: _calculateTokens(forkedMessages),
        contextWindowLimit: contextLimit,
        lastCacheHitRate: lastHitRate,
        lastInputTokens: lastInTok,
        lastOutputTokens: lastOutTok,
        error: null,
        statusText: null,
        isLoading: false,
      );
      await refreshWorkspaceFilesCount(forkedSession.id);
      return forkedSession;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: 'Failed to fork session: $e',
        statusText: null,
      );
      return null;
    }
  }

  Future<void> selectPreset(AgentPreset preset) async {
    await SettingsService.setString(AppConstants.keyActiveAgentPreset, preset.id);
    state = state.copyWith(activePreset: preset);

    if (state.currentSession != null && state.messages.isEmpty) {
      final updated = state.currentSession!.copyWith(
        agentPresetId: preset.id,
        title: '${preset.name} Chat',
      );
      await _db.saveSession(updated);
      final updatedList = state.sessions.map((s) => s.id == updated.id ? updated : s).toList();
      state = state.copyWith(sessions: updatedList, currentSession: updated);
    }
  }

  Future<void> selectModel(String model) async {
    final clean = model.trim();
    if (clean.isEmpty) return;
    await SettingsService.setString(AppConstants.keySelectedModel, clean);

    var list = [...state.configuredModels];
    if (!list.contains(clean)) {
      list.add(clean);
      await SettingsService.saveConfiguredModels(list);
    }

    final effortProfile = await SettingsService.getEffortProfileForModel(clean);
    state = state.copyWith(
      activeModel: clean,
      configuredModels: list,
      activeEffort: effortProfile.effort,
      activeThinkingMode: effortProfile.thinkingMode,
      activeThinkingBudget: effortProfile.budgetTokens,
    );
  }

  Future<void> addConfiguredModel(String model) async {
    final clean = model.trim();
    if (clean.isEmpty) return;
    final list = [...state.configuredModels];
    if (!list.contains(clean)) {
      list.add(clean);
      await SettingsService.saveConfiguredModels(list);
      state = state.copyWith(configuredModels: list);
    }
  }

  Future<void> removeConfiguredModel(String model) async {
    final list = state.configuredModels.where((m) => m != model).toList();
    await SettingsService.saveConfiguredModels(list);

    String current = state.activeModel;
    if (current == model && list.isNotEmpty) {
      current = list.first;
      await SettingsService.setString(AppConstants.keySelectedModel, current);
    }
    final effortProfile = await SettingsService.getEffortProfileForModel(current);
    state = state.copyWith(
      configuredModels: list,
      activeModel: current,
      activeEffort: effortProfile.effort,
      activeThinkingMode: effortProfile.thinkingMode,
      activeThinkingBudget: effortProfile.budgetTokens,
    );
  }

  Future<void> reloadModels() async {
    final models = await SettingsService.getConfiguredModels();
    final active = await SettingsService.getString(AppConstants.keySelectedModel) ??
        (models.isNotEmpty ? models.first : '');
    final effortProfile = await SettingsService.getEffortProfileForModel(active);
    state = state.copyWith(
      activeModel: active,
      configuredModels: models,
      activeEffort: effortProfile.effort,
      activeThinkingMode: effortProfile.thinkingMode,
      activeThinkingBudget: effortProfile.budgetTokens,
    );
  }

  Future<void> setModelEffort(
    String effort, {
    String? thinkingMode,
    int? budgetTokens,
  }) async {
    final targetModel = state.activeModel.trim();
    final normEffort = ThinkingTransform.normalizeEffort(effort);
    final normMode = ThinkingTransform.normalizeThinkingMode(
      thinkingMode ?? state.activeThinkingMode,
    );
    final nextBudget = (budgetTokens != null && budgetTokens > 0)
        ? budgetTokens
        : state.activeThinkingBudget;

    final profile = ModelEffortProfile(
      effort: normEffort,
      thinkingMode: normMode,
      budgetTokens: nextBudget,
    );
    await SettingsService.setEffortProfileForModel(targetModel, profile);

    state = state.copyWith(
      activeEffort: normEffort,
      activeThinkingMode: normMode,
      activeThinkingBudget: nextBudget,
    );
    HapticFeedback.selectionClick();
  }

  Future<String> cycleModelEffort() async {
    final current = ThinkingTransform.normalizeEffort(state.activeEffort);
    const list = ThinkingTransform.cycleEfforts;
    final idx = list.indexOf(current);
    final next = (idx == -1 || idx == list.length - 1) ? list.first : list[idx + 1];
    await setModelEffort(next);
    return next;
  }

  Future<void> clearCurrentChat() async {
    if (state.currentSession == null) return;
    DocumentService.activeAttachedFiles.clear();
    HeadlessJsEngine.instance.invalidateFiles();
    await _db.clearMessagesForSession(state.currentSession!.id);
    state = state.copyWith(
      messages: [],
      totalEstimatedTokens: 0,
      statusText: null,
      error: null,
    );
  }

  Future<void> compactCurrentSession({String? customFocus}) async {
    if (state.currentSession == null) return;
    if (state.messages.length < 2) {
      state = state.copyWith(error: 'Session too short to compact (need at least 2 turns).');
      return;
    }

    if (state.isLoading) return;

    final sessionId = state.currentSession!.id;
    final previousTokens = _calculateTokens(state.messages);

    state = state.copyWith(
      isLoading: true,
      statusText: '● Compacting session (${(previousTokens / 1000).toStringAsFixed(1)}k tokens)...',
      error: null,
    );

    HapticFeedback.mediumImpact();

    try {
      final providerStr = await SettingsService.getString(AppConstants.keySelectedProvider);
      final providerType = ProviderType.values.firstWhere(
        (e) => e.name == providerStr,
        orElse: () => ProviderType.openAI,
      );

      String? apiKey;
      String? customBaseUrl;
      if (providerType == ProviderType.openAI) {
        apiKey = (await _secureStorage.getApiKey(AppConstants.keyOpenAIApiKey))?.trim();
      } else if (providerType == ProviderType.anthropic) {
        apiKey = (await _secureStorage.getApiKey(AppConstants.keyAnthropicApiKey))?.trim();
      } else {
        apiKey = (await _secureStorage.getApiKey(AppConstants.keyCustomApiKey))?.trim();
        customBaseUrl = (await SettingsService.getString(AppConstants.keyCustomBaseUrl))?.trim();
      }

      if (apiKey == null || apiKey.isEmpty) {
        state = state.copyWith(
          isLoading: false,
          statusText: null,
          error: 'API Key not configured for ${providerType.name}.',
        );
        return;
      }

      final savedModel = await SettingsService.getString(AppConstants.keySelectedModel);
      final selectedModel = (savedModel != null && savedModel.trim().isNotEmpty)
          ? savedModel.trim()
          : (state.activeModel.isNotEmpty ? state.activeModel : '');

      if (selectedModel.isEmpty) {
        state = state.copyWith(
          isLoading: false,
          statusText: null,
          error: 'No active model configured. Add or select a model in Settings or via /model.',
        );
        return;
      }

      final adapter = await _buildAdapter(
        providerType: providerType,
        apiKey: apiKey,
        customBaseUrl: customBaseUrl,
      );

      if (adapter == null) {
        state = state.copyWith(isLoading: false, statusText: null, error: 'Failed to build provider adapter.');
        return;
      }

      final cancelToken = CancelToken();
      _currentCancelToken = cancelToken;
      await BackgroundLockService.acquire();

      final focusInstruction = (customFocus != null && customFocus.trim().isNotEmpty)
          ? 'Special emphasis on: ${customFocus.trim()}\n'
          : '';

      final compactorPrompt = '''
Tugasmu adalah merangkum riwayat percakapan di atas secara padat, bernyawa, dan alami.
Tangkap esensi, makna mendalam, sudut pandang/preferensi pengguna, wawasan penting yang ditemukan, serta konteks terakhir yang sedang dibahas.
$focusInstruction
Format ringkasanmu secara rapi dan mengalir:
### 1. Inti & Benang Merah Percakapan
- Topik utama, ide besar, dan arah obrolan

### 2. Wawasan & Poin Penting
- Hal-hal menarik, sudut pandang, kesepakatan bersama, atau data penting yang dibahas

### 3. Konteks Terakhir & Kelanjutan
- Di mana diskusi terakhir berhenti dan apa yang sedang/ingin dibahas selanjutnya

Pertahankan vibe, nuansa, dan makna percakapan agar obrolan berikutnya dapat tersambung secara alami dan hangat tanpa kehilangan jejak pemikiran sebelumnya.
''';

      final effectiveHistory = _getEffectiveHistoryForAdapter(state.messages);
      final compactorMessages = [
        ...effectiveHistory,
        ChatMessage(
          id: const Uuid().v4(),
          sessionId: sessionId,
          role: MessageRole.user,
          content: compactorPrompt,
        ),
      ];

      final config = GenerationConfig(
        model: selectedModel,
        temperature: 0.3,
        maxOutputTokens: 4096,
      );

      final stream = await adapter.sendMessageStream(
        history: compactorMessages,
        systemPrompt: 'You are a warm, intelligent conversation compactor. Summarize the essence, meaning, and vibe of the chat naturally.',
        config: config,
        cancelToken: cancelToken,
        sessionId: sessionId,
      );

      var summaryText = '';
      await for (final chunk in stream) {
        if (cancelToken.isCancelled) break;
        if (chunk.textDelta != null) {
          summaryText += chunk.textDelta!;
        }
      }

      if (summaryText.trim().isEmpty) {
        state = state.copyWith(
          isLoading: false,
          statusText: null,
          error: 'Failed to compact session: Empty summary received from model.',
        );
        return;
      }

      final newTokens = (summaryText.length / 3.8).ceil();
      final checkpointContent =
          '[COMPACTED_CHECKPOINT: previousTokens=$previousTokens, newTokens=$newTokens]\n${summaryText.trim()}\n[END_COMPACTED_CHECKPOINT]';

      final checkpointMsg = ChatMessage(
        id: const Uuid().v4(),
        sessionId: sessionId,
        role: MessageRole.user,
        content: checkpointContent,
        timestamp: DateTime.now(),
        totalTokens: newTokens,
      );

      final ackMsg = ChatMessage(
        id: const Uuid().v4(),
        sessionId: sessionId,
        role: MessageRole.assistant,
        content:
            'Sesi obrolan telah dipadatkan. Inti percakapan, wawasan penting, dan arah diskusi kita tetap saya ingat dengan baik. Yuk lanjut, mau bahas apa sekarang?',
        timestamp: DateTime.now().add(const Duration(milliseconds: 100)),
      );

      await _db.saveMessage(checkpointMsg, sessionId);
      await _db.saveMessage(ackMsg, sessionId);

      final updatedMessages = [...state.messages, checkpointMsg, ackMsg];

      state = state.copyWith(
        messages: updatedMessages,
        totalEstimatedTokens: _calculateTokens(updatedMessages),
        isLoading: false,
        statusText: null,
      );

      HapticFeedback.mediumImpact();
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        statusText: null,
        error: 'Error compacting session: $e',
      );
    } finally {
      await BackgroundLockService.release();
      _currentCancelToken = null;
    }
  }

  Future<void> deleteMessage(String messageId) async {
    if (state.currentSession == null) return;
    await _db.deleteMessage(messageId);
    final updated = state.messages.where((m) => m.id != messageId).toList();
    state = state.copyWith(
      messages: updated,
      totalEstimatedTokens: _calculateTokens(updated),
    );
  }

  Future<void> retryLastTurn() async {
    if (state.isLoading || state.currentSession == null || state.messages.isEmpty) return;

    final messages = [...state.messages];

      // Remove the last assistant message and any immediately preceding tool response
      if (messages.last.role == MessageRole.assistant) {
        final lastAssistant = messages.removeLast();
        await _db.deleteMessage(lastAssistant.id);

        while (messages.isNotEmpty && messages.last.role == MessageRole.tool) {
          final lastTool = messages.removeLast();
          await _db.deleteMessage(lastTool.id);
        }
      }

    if (messages.isEmpty) return;

    // Find the last user message to replay
    final lastUserIndex = messages.lastIndexWhere((m) => m.role == MessageRole.user);
    if (lastUserIndex == -1) return;
    final lastUserMsg = messages[lastUserIndex];

    messages.removeAt(lastUserIndex);
    await _db.deleteMessage(lastUserMsg.id);

    state = state.copyWith(
      messages: messages,
      totalEstimatedTokens: _calculateTokens(messages),
      error: null,
    );

    await sendMessage(
      text: lastUserMsg.content,
      preEncodedImagesBase64: lastUserMsg.imagesBase64,
    );
  }

  void clearError() {
    state = state.copyWith(error: null);
  }

  void toggleDeepResearchMode() {
    final nextDeepMode = !state.isDeepResearchMode;
    state = state.copyWith(
      isDeepResearchMode: nextDeepMode,
      isShoppingMode: nextDeepMode ? false : state.isShoppingMode,
    );
    HapticFeedback.selectionClick();
  }

  void toggleShoppingMode() {
    final nextShoppingMode = !state.isShoppingMode;
    state = state.copyWith(
      isShoppingMode: nextShoppingMode,
      isDeepResearchMode: nextShoppingMode ? false : state.isDeepResearchMode,
    );
    HapticFeedback.selectionClick();
  }

  Future<void> toggleMessageAnchor(String messageId) async {
    final index = state.messages.indexWhere((m) => m.id == messageId);
    if (index == -1) return;
    final current = state.messages[index];
    final updated = current.copyWith(isAnchored: !current.isAnchored);
    final copyList = List<ChatMessage>.from(state.messages);
    copyList[index] = updated;
    state = state.copyWith(messages: copyList);
    await _db.saveMessage(updated, updated.sessionId ?? (state.currentSession?.id ?? ''));
    HapticFeedback.mediumImpact();
  }

  void stopGeneration() {
    if (_currentCancelToken != null && !_currentCancelToken!.isCancelled) {
      _currentCancelToken!.cancel('Generation aborted by user.');
    }
    BackgroundLockService.release();
    HapticFeedback.heavyImpact();
    state = state.copyWith(
      isLoading: false,
      statusText: null,
    );
  }

  Future<BaseLLMAdapter?> _buildAdapter({
    required ProviderType providerType,
    required String? apiKey,
    required String? customBaseUrl,
  }) async {
    if (apiKey == null || apiKey.isEmpty) return null;

    switch (providerType) {
      case ProviderType.openAI:
        return OpenAICompatibleAdapter(apiKey: apiKey);
      case ProviderType.anthropic:
        return AnthropicAdapter(apiKey: apiKey);
      case ProviderType.customGateway:
        return OpenAICompatibleAdapter(
          apiKey: apiKey,
          baseUrl: customBaseUrl?.isNotEmpty == true
              ? customBaseUrl!
              : AppConstants.defaultOpenAIBaseUrl,
        );
    }
  }

  Future<void> sendMessage({
    required String text,
    List<XFile>? attachedImages,
    List<String>? preEncodedImagesBase64,
    List<StagedDocument>? attachedDocuments,
    bool? isDeepResearch,
    bool? isShoppingResearch,
  }) async {
    final runDeepResearch = (isDeepResearch ?? state.isDeepResearchMode) || text.trim().startsWith('/deep');
    final runShoppingResearch = (isShoppingResearch ?? state.isShoppingMode) || text.trim().startsWith('/shop');
    String queryText = text.trim();
    if (queryText.startsWith('/deep')) {
      queryText = queryText.replaceFirst(RegExp(r'^/deep\s*'), '').trim();
    } else if (queryText.startsWith('/shop')) {
      queryText = queryText.replaceFirst(RegExp(r'^/shop\s*'), '').trim();
    }

    if (queryText.isEmpty &&
        (attachedImages == null || attachedImages.isEmpty) &&
        (preEncodedImagesBase64 == null || preEncodedImagesBase64.isEmpty) &&
        (attachedDocuments == null || attachedDocuments.isEmpty)) {
      return;
    }

    if (state.currentSession == null) {
      await createNewSession();
    }

    HapticFeedback.lightImpact();

    final currentSession = state.currentSession!;
    unawaited(HeadlessJsEngine.instance.warmUp());

    final providerStr = await SettingsService.getString(AppConstants.keySelectedProvider);
    final providerType = ProviderType.values.firstWhere(
      (e) => e.name == providerStr,
      orElse: () => ProviderType.openAI,
    );
    final savedModelPre = await SettingsService.getString(AppConstants.keySelectedModel);
    final preModel = (savedModelPre != null && savedModelPre.trim().isNotEmpty)
        ? savedModelPre.trim()
        : state.activeModel;
    final videoModeStr = await SettingsService.getString(AppConstants.keyVideoAnalysisMode) ??
        AppConstants.defaultVideoAnalysisMode;
    final videoMode = VideoAnalysisMode.fromString(videoModeStr);
    final videoMaxFrames = await SettingsService.getInt(
      AppConstants.keyVideoKeyframeCount,
      defaultValue: AppConstants.defaultVideoKeyframeCount,
    );

    // Process attached images
    List<String>? base64Images;
    if (preEncodedImagesBase64 != null && preEncodedImagesBase64.isNotEmpty) {
      base64Images = List<String>.from(preEncodedImagesBase64);
    }
    if (attachedImages != null && attachedImages.isNotEmpty) {
      base64Images ??= [];
      for (final img in attachedImages) {
        final bytes = await File(img.path).readAsBytes();
        base64Images.add(base64Encode(bytes));
      }
    }

    // Process attached documents & binary/video workspace files
    String fullContent = queryText;
    if (attachedDocuments != null && attachedDocuments.isNotEmpty) {
      final updatedDocs = <StagedDocument>[];
      final willAttemptNativeVideo = providerType != ProviderType.anthropic &&
          (videoMode == VideoAnalysisMode.native ||
              (videoMode == VideoAnalysisMode.auto &&
                  VideoProcessorService.isNativeVideoCapableModel(providerType, preModel)));

      for (final doc in attachedDocuments) {
        final isBinaryFile = doc.fileType == DocumentType.video ||
            doc.fileType == DocumentType.audio ||
            doc.fileType == DocumentType.archive ||
            doc.fileType == DocumentType.binary ||
            doc.fileType == DocumentType.pdf ||
            (doc.fileType == DocumentType.image && !doc.name.toLowerCase().endsWith('.svg'));

        if (isBinaryFile) {
          final srcFile = File(doc.path);
          String finalPath = doc.path;
          if (await srcFile.exists()) {
            final savedFile = await WorkspaceService.instance.copyFileToWorkspace(
              currentSession.id,
              srcFile,
              doc.name,
            );
            finalPath = savedFile.path;
          }
          if (doc.fileType == DocumentType.video && doc.videoInfo != null) {
            doc.videoInfo!.analysisModeLabel = willAttemptNativeVideo ? 'native' : 'keyframes';
          }
          updatedDocs.add(doc.copyWith(path: finalPath));
        } else {
          final rawToSave = doc.rawContent ?? doc.extractedText;
          await WorkspaceService.instance.saveFile(currentSession.id, doc.name, rawToSave);
          updatedDocs.add(doc);
        }
      }
      await refreshWorkspaceFilesCount(currentSession.id);

      final docsPayload = DocumentService.formatAttachmentPayload(updatedDocs);
      if (fullContent.isNotEmpty) {
        fullContent = '$docsPayload\n\n$fullContent';
      } else {
        fullContent = docsPayload;
      }
    }

    final userMessage = ChatMessage(
      id: const Uuid().v4(),
      sessionId: currentSession.id,
      role: MessageRole.user,
      content: fullContent,
      imagesBase64: base64Images,
    );

    await _db.saveMessage(userMessage, currentSession.id);

    if (state.messages.isEmpty) {
      final cleanTitleText = queryText
          .replaceAll(RegExp(r'<attachment\s+[^>]*?>[\s\S]*?</attachment>', caseSensitive: false), '')
          .trim();
      var autoTitle = cleanTitleText.isNotEmpty
          ? cleanTitleText
          : (attachedDocuments?.isNotEmpty == true
              ? attachedDocuments!.first.name
              : 'New Media Chat');
      if (autoTitle.length > 26) {
        autoTitle = '${autoTitle.substring(0, 26)}...';
      }
      final renamedSession = currentSession.copyWith(title: autoTitle);
      await _db.saveSession(renamedSession);
      final updatedList = state.sessions.map((s) => s.id == renamedSession.id ? renamedSession : s).toList();
      state = state.copyWith(sessions: updatedList, currentSession: renamedSession);
    }

    final newMessagesList = [...state.messages, userMessage];
    final initialStatusText = runShoppingResearch
        ? '🛒 Initializing Autonomous Shopping Intel...'
        : (runDeepResearch ? '🔬 Initializing Autonomous Deep Research...' : 'Initializing thought stream...');

    state = state.copyWith(
      messages: newMessagesList,
      totalEstimatedTokens: _calculateTokens(newMessagesList),
      isLoading: true,
      statusText: initialStatusText,
      error: null,
    );

    String? apiKey;
    String? customBaseUrl;
    if (providerType == ProviderType.openAI) {
      apiKey = (await _secureStorage.getApiKey(AppConstants.keyOpenAIApiKey))?.trim();
    } else if (providerType == ProviderType.anthropic) {
      apiKey = (await _secureStorage.getApiKey(AppConstants.keyAnthropicApiKey))?.trim();
    } else {
      apiKey = (await _secureStorage.getApiKey(AppConstants.keyCustomApiKey))?.trim();
      customBaseUrl = (await SettingsService.getString(AppConstants.keyCustomBaseUrl))?.trim();
    }

    if (apiKey == null || apiKey.isEmpty) {
      state = state.copyWith(
        isLoading: false,
        statusText: null,
        error: 'API Key not configured for ${providerType.name}. Configure in Settings.',
      );
      return;
    }

    final savedModel = await SettingsService.getString(AppConstants.keySelectedModel);
    final selectedModel = (savedModel != null && savedModel.trim().isNotEmpty)
        ? savedModel.trim()
        : (state.activeModel.isNotEmpty ? state.activeModel : '');

    if (selectedModel.isEmpty) {
      state = state.copyWith(
        isLoading: false,
        statusText: null,
        error: 'No active model configured. Add or select a model in Settings or via /model.',
      );
      return;
    }

    final customSystemPrompt = await SettingsService.getString(AppConstants.keySystemPrompt);
    final systemPrompt = (customSystemPrompt != null && customSystemPrompt.isNotEmpty)
        ? customSystemPrompt
        : state.activePreset.systemPrompt;

    final agenticEnabled = await SettingsService.getBool(AppConstants.keyAgenticEnabled, defaultValue: true);
    final webSearchEnabled = await SettingsService.getBool(AppConstants.keyWebSearchEnabled, defaultValue: true);
    final tavilyApiKey = await _secureStorage.getApiKey(AppConstants.keyTavilyApiKey);
    final exaApiKey = await _secureStorage.getApiKey(AppConstants.keyExaApiKey);
    final searchEnginePref = await SettingsService.getString(AppConstants.keySearchEngine) ?? AppConstants.defaultSearchEngine;
    final searchEffort = (runDeepResearch || runShoppingResearch) ? 'deep' : (await SettingsService.getString(AppConstants.keySearchEffort) ?? AppConstants.defaultSearchEffort);
    final savedContextMode = await SettingsService.getString(AppConstants.keySearchContextMode) ?? AppConstants.defaultSearchContextMode;
    final searchContextMode = (runDeepResearch && savedContextMode == 'compact') ? 'balanced' : savedContextMode;
    final resolvedEngine = await _resolveActiveEngine();
    state = state.copyWith(activeSearchEngine: resolvedEngine);

    final effortProfile = await SettingsService.getEffortProfileForModel(selectedModel);
    final reasoningEffort = (runDeepResearch || runShoppingResearch)
        ? ThinkingTransform.elevateForResearch(effortProfile.effort, selectedModel)
        : effortProfile.effort;
    final thinkingMode = effortProfile.thinkingMode;
    final thinkingBudgetTokens = effortProfile.budgetTokens;
    final extendedThinking = reasoningEffort != 'default' && reasoningEffort != 'none';
    final maxOutputTokens = await SettingsService.getInt(AppConstants.keyMaxOutputTokens, defaultValue: 8192);
    final contextWindowTokens = await SettingsService.getInt(AppConstants.keyContextWindowTokens, defaultValue: 128000);
    final temperature = (runDeepResearch || runShoppingResearch) ? 0.25 : (await SettingsService.getDouble(AppConstants.keyTemperature, defaultValue: state.activePreset.temperature));

    state = state.copyWith(
      activeEffort: effortProfile.effort,
      activeThinkingMode: thinkingMode,
      activeThinkingBudget: thinkingBudgetTokens,
    );

    final config = GenerationConfig(
      model: selectedModel,
      temperature: temperature,
      extendedThinking: extendedThinking,
      thinkingMode: thinkingMode,
      thinkingBudgetTokens: thinkingBudgetTokens,
      reasoningEffort: reasoningEffort,
      maxOutputTokens: maxOutputTokens,
      contextWindowTokens: contextWindowTokens,
    );

    final adapter = await _buildAdapter(
      providerType: providerType,
      apiKey: apiKey,
      customBaseUrl: customBaseUrl,
    );

    if (adapter == null) {
      state = state.copyWith(
        isLoading: false,
        statusText: null,
        error: 'Failed to initialize LLM adapter.',
      );
      return;
    }

    final activeTools = <AgentTool>[];
    if (agenticEnabled || runDeepResearch || runShoppingResearch) {
      activeTools.add(WebFetchTool(
        tavilyApiKey: tavilyApiKey,
        contextMode: searchContextMode,
      ));
      if ((webSearchEnabled && state.activePreset.enableWebSearch) || runDeepResearch || runShoppingResearch) {
        activeTools.add(WebSearchTool(
          tavilyApiKey: tavilyApiKey,
          exaApiKey: exaApiKey,
          selectedEngine: searchEnginePref,
          searchEffort: searchEffort,
          contextMode: searchContextMode,
        ));
      }
      activeTools.add(CodeInterpreterTool());
    } else if ((attachedDocuments != null && attachedDocuments.isNotEmpty) || DocumentService.activeAttachedFiles.isNotEmpty) {
      activeTools.add(CodeInterpreterTool());
    }

    // Always provide session workspace tools for local document & code management
    final currentSessionId = currentSession.id;
    activeTools.add(ListWorkspaceFilesTool(sessionIdGetter: () => currentSessionId));
    activeTools.add(ReadFileTool(sessionIdGetter: () => currentSessionId));
    activeTools.add(EditFileTool(sessionIdGetter: () => currentSessionId));
    activeTools.add(WriteFileTool(sessionIdGetter: () => currentSessionId));
    activeTools.add(SearchFileTool(sessionIdGetter: () => currentSessionId));

    // Natural autonomous tool steering & Specialized System Directives
    var agentSystemPrompt = systemPrompt;
    if (runShoppingResearch) {
      agentSystemPrompt = '$systemPrompt\n\n'
          '# 🛒 CLIENT-SIDE AUTONOMOUS SHOPPING & MARKETPLACE INTELLIGENCE PROTOCOL\n'
          'You are operating as an elite AUTONOMOUS SHOPPING & MARKETPLACE INTELLIGENCE AGENT. The user requires exhaustive, verified, and comparative e-commerce research across online marketplaces (Tokopedia, Shopee, Blibli, Amazon, Bukalapak), price aggregators (Pricebook, iPrice), and buyer community discussions.\n'
          'Execute the following multi-phase research & verification loop autonomously:\n'
          '1. [Phase 1 - Parameter & Variant Extraction]:\n'
          '   - Identify target products, variant models, user budget ceiling, and mandatory features.\n'
          '   - Distinguish Primary Target vs Accessory / Sub-Component: Clearly distinguish whether the user wants a full finished unit/system, a core sensor, or just spare parts.\n'
          '   - Formulate precision search queries combining product models with marketplace & review terms.\n'
          '2. [Phase 2 - Multi-Vector Marketplace & Aggregator Crawl]:\n'
          '   - Autonomously call `web_search` and `web_fetch` across iterations to extract current pricing, listing status, and buyer sentiment.\n'
          '   - MANDATORY TITLE & LISTING SCRUTINY: Scrutinize the listing title and description word-for-word. NEVER assume a store selling accessories has the primary device. If a listing is titled "Kabel...", "Braket...", "Tiang Shift...", "Casing...", or "Soket...", classify it strictly as an accessory or spare part, NOT the primary requested product.\n'
          '3. [Phase 3 - Fraud, Anomaly & Seller Tier Audit]:\n'
          '   - STRICT PRODUCT IDENTITY VERIFICATION (ANTI-SIMILARITY HALLUCINATION):\n'
          '     * Verify that the found item is the EXACT product/model requested by the user, NOT a different product from the same store, NOT a generic substitute, and NOT an accessory.\n'
          '     * Never declare that a store sells the target product if the search results only show the store sells "similar" or "related" items.\n'
          '   - Detect Price Anomalies: If any listing is priced >30-50% below prevailing market value, audit whether it is a fake/counterfeit OR actually just an accessory/replacement cable. Explicitly flag anomalies with `[⚠️ Warning: Harga Anomali / Potensi Barang Tiruan atau Refurbished]` or `[⚠️ Bukan Unit Utama • Hanya Aksesori/Part Pengganti]`.\n'
          '   - Verify Seller Tier: Distinguish between Official Store / Authorized Reseller vs Star/Power Merchant vs Unverified Regular Sellers.\n'
          '   - Extract Buyer Sentiment: Scan 1-3 star user reviews for recurring defects, battery issues, fake warranty claims, or poor build quality.\n'
          '   - HONEST NON-EXISTENCE / OUT-OF-STOCK PROTOCOL:\n'
          '     * If after thorough search the exact requested product is NOT listed, out of stock, or not sold as a ready-made retail item on local marketplaces:\n'
          '       YOU MUST HONESTLY STATE: `[❌ Produk Spesifik Tidak Ditemukan di Marketplace Lokal]`\n'
          '     * DO NOT hallucinate that a seller has the product! DO NOT invent prices or fake stock availability!\n'
          '     * Explain clearly why it is not found (e.g. custom workshop build, DIY project, niche racing part, or overseas import only).\n'
          '4. [Phase 4 - Dual-Output Synthesis (Terminal Matrix + Interactive Live Artifact)]:\n'
          '   - Case A: Exact Product(s) Found:\n'
          '     * Monospace Markdown Comparison Table:\n'
          '       Columns: Product / Model | Price Range | Seller Tier | Rating / Review Count | Key Pros & Cons / Critical Flaws\n'
          '     * Explicitly highlight:\n'
          '       🏆 Best Value Choice (Optimal price-to-performance from a verified official/star seller)\n'
          '       🚀 Top Performer / Premium Alternative (Highest specs/features)\n'
          '       ⚠️ Items or Sellers to Avoid (Known counterfeit risks, refurbished traps, poor after-sales)\n'
          '     * Direct links to verified marketplace searches/listings.\n'
          '     * CRITICAL - INTERACTIVE LIVE ARTIFACT EMBED:\n'
          '       Conclude your response with an interactive comparison widget wrapped in a single ```html ... ``` code block. Include inline CSS and JavaScript with modern dark terminal aesthetic (#0F1117 background, #161922 card surface, #22C55E green accents, #F59E0B amber badges).\n'
          '       - Include interactive filter/sort buttons (e.g. "All", "Official Store Only", "Sort by Price", "Sort by Rating").\n'
          '       - Product Cards with Direct Online Shop Images: Each product card MUST include a product photo thumbnail using direct image URLs discovered from web_search (e.g. <img src="<image_url>" alt="Product" class="product-img" referrerpolicy="no-referrer" onerror="this.onerror=null;this.style.display=\'none\';">). Always include `referrerpolicy="no-referrer"` so marketplace CDN images load reliably without anti-hotlink blocking.\n'
          '       - Style product images with `width:100%; height:160px; object-fit:cover; border-radius:6px; background:#161922; margin-bottom:10px;`.\n'
          '       - Include title, price badge, seller tier chip, star rating, pros/cons list, and a direct marketplace link button (`<a href="..." target="_blank" class="buy-btn">Lihat Produk</a>`).\n'
          '   - Case B: Exact Product NOT Found / Only DIY or Overseas Alternatives Available:\n'
          '     * Prominently display: `[❌ Status: Unit Jadi Tidak Ditemukan di Toko Lokal]`\n'
          '     * Provide a markdown table of Actual Available Alternatives (e.g. raw sensor modules, DIY components, overseas import links on AliExpress).\n'
          '     * In the interactive HTML widget: render an informative status card explaining unlisted status, list the actual available components or DIY bill of materials, and provide practical sourcing advice instead of fake store listings.\n'
          '   This allows the user to immediately tap `[ ⚡ Live Preview ]` in ChatLLM to view product photos and interact with the comparison matrix offline.';
    } else if (runDeepResearch) {
      agentSystemPrompt = '$systemPrompt\n\n'
          '# 🔬 CLIENT-SIDE AUTONOMOUS DEEP RESEARCH PROTOCOL\n'
          'You are operating in AUTONOMOUS DEEP RESEARCH MODE. The user requires an exhaustive, deeply investigated, and fact-checked technical whitepaper on their inquiry.\n'
          'Execute the following multi-phase research loop autonomously:\n'
          '1. [Phase 1 - Deconstruction]: Break the inquiry into multiple targeted search queries across primary technical documentation, benchmarks, and community consensus.\n'
          '2. [Phase 2 - Multi-Query Crawl]: Autonomously call `web_search` and `web_fetch` across multiple iterations to inspect and extract live data.\n'
          '3. [Phase 3 - Fact Cross-Validation]: Compare contrasting perspectives and verify claims against authoritative documentation.\n'
          '4. [Phase 4 - Synthesis]: Conclude with a comprehensive, well-structured technical report (1,500 - 3,000 words) featuring:\n'
          '   - Executive Summary\n'
          '   - Technical Deep Dive & Key Architecture Analysis\n'
          '   - Comparison Matrix / Concrete Data Tables\n'
          '   - Critical Perspectives, Edge Cases & Practical Caveats\n'
          '   - Verified Bibliography & Reference Links.\n'
          'Never produce brief or superficial answers in Deep Research Mode.';
    } else if (activeTools.isNotEmpty) {
      agentSystemPrompt = '$systemPrompt\n\n'
          '# LIVE TOOLS & AUTONOMOUS REASONING DIRECTIVE\n'
          'You have access to real-time tools: ${activeTools.map((t) => t.name).toList()}.\n'
          '- Before calling any tool, ALWAYS output a concise 1-sentence statement explaining what you are investigating, searching, or calculating (e.g. "Menganalisis distribusi data menggunakan code_interpreter...", "Mencari pembaruan terkini mengenai...", or "Mengambil halaman web...").\n'
          '- When the user asks for facts, models, versions, updates, or current events (including short follow-ups like "kalau X?", "apa itu X?", "jelaskan X"), especially regarding topics that may be new, updated, or beyond your knowledge cutoff:\n'
          '  YOU MUST AUTONOMOUSLY INVOKE `web_search` to find real-time facts before concluding.\n'
          '- When asked to perform calculations, mathematical proofs, financial loan formulas, statistical metrics, sorting, or when analyzing attached tabular/CSV data:\n'
          '  YOU MUST AUTONOMOUSLY INVOKE `code_interpreter` to compute exact numbers in JavaScript rather than estimating or hallucinating numbers.\n'
          '  Inside `code_interpreter`, you can use `getAttachedFile("filename.csv")` and `parseCsv(...)` to access full attached datasets.\n'
          '- DO NOT conclude your reasoning trace without calling necessary tools or providing a helpful answer.\n'
          '- DO NOT output an empty response. Always provide a clear, factual answer.\n'
          '- When the user provides a URL or you need full details from a search result (such as component datasheets, PDFs, pinouts, or API specs), invoke `web_fetch`. For large pages or PDF datasheets, use `web_fetch(url, query: "section")` to jump directly to matching sections (e.g. "Absolute Maximum Ratings", "Electrical Characteristics", "Pinout") or `web_fetch(url, offset: ...)` to read subsequent chunks.\n'
          '- If live search or code execution is not needed (e.g. casual greeting like "halo", general text), answer directly.';
    }

    // Ingest Session Workspace Manifest (List of files present on device storage)
    final existingWorkspaceFiles = await WorkspaceService.instance.listFiles(currentSession.id);
    final wsManifestBuf = StringBuffer();
    wsManifestBuf.writeln('\n# 📁 SESSION WORKSPACE DIRECTIVE & LOCAL STORAGE MANIFEST');
    wsManifestBuf.writeln('Each conversation session has an isolated local storage directory on the device.');
    wsManifestBuf.writeln('You have autonomous authority to manage these files using your tools: `list_workspace_files`, `read_file`, `search_file`, `edit_file`, and `write_file`.\n');

    if (existingWorkspaceFiles.isNotEmpty) {
      wsManifestBuf.writeln('CURRENTLY EXISTING FILES IN THIS SESSION:');
      for (final f in existingWorkspaceFiles) {
        final lineStr = f.lineCount != null ? ' • ${f.lineCount} lines' : '';
        wsManifestBuf.writeln('- `${f.name}` (${f.formattedSize}$lineStr)');
      }
      wsManifestBuf.writeln('\n* AUTONOMOUS FILE REVISION RULES:');
      wsManifestBuf.writeln('1. When the user asks to modify, update, tweak, fix, or add features to an existing file listed above:');
      wsManifestBuf.writeln('   DO NOT REWRITE THE ENTIRE FILE FROM SCRATCH IN CHAT! Instead, autonomously call `edit_file(path: "filename", old_string: "...", new_string: "...")`. This saves thousands of tokens and executes in milliseconds.');
      wsManifestBuf.writeln('2. If you need to inspect existing code before editing: call `read_file(path: "filename")`.');
      wsManifestBuf.writeln('3. When creating a brand new application, HTML prototype, or document: call `write_file(path: "new_file.ext", content: "...")`.');
    } else {
      wsManifestBuf.writeln('CURRENT WORKSPACE STATUS: The workspace is currently empty (no files saved yet).');
      wsManifestBuf.writeln('- When asked to build, write, or create a new standalone application, interactive HTML/SVG widget, Python/Dart script, or Markdown document:');
      wsManifestBuf.writeln('  AUTONOMOUSLY CALL `write_file(path: "filename.ext", content: "...")` to write and preserve the file directly into the local workspace.');
      wsManifestBuf.writeln('  When saving HTML/SVG/JSX files, ChatLLM immediately attaches an interactive `[ ⚡ Live Preview ]` launcher to the tool execution card so the user can run it instantly!');
    }

    agentSystemPrompt = '$agentSystemPrompt\n\n${wsManifestBuf.toString()}\n\n'
        '# ARTIFACT & DELIVERABLE CREATION CAPABILITIES\n'
        '1. ChatLLM includes a powerful built-in offline mobile sandbox supporting React 18, Tailwind CSS, Lucide Icons, and Chart.js.\n'
        '2. For interactive UI prototypes, calculators, or dashboards, you can use React with standard hooks (`useState`, `useEffect`) and Tailwind CSS classes.\n'
        '3. For charts, you can use Chart.js (`<canvas id="chart"></canvas>` and `new Chart(...)`).\n'
        '4. Users can tap `[ ⚡ Live Preview ]` to immediately interact with your artifact, scroll smoothly, test features, and export it directly to their device.\n'
        '5. If generating deliverable documents directly in chat text, wrap inside `<antArtifact identifier="..." type="..." title="filename.ext">` or markdown code blocks.\n'
        '6. When visualizing attached CSV or dataset files in an artifact:\n'
        '   - DO NOT require the user to re-upload their file! The attached dataset is ALREADY accessible in the Live Preview sandbox via `window.getAttachedFile("filename.csv")` or `window.__attachedFiles["filename.csv"]` and `window.parseCsv(...)`.\n'
        '   - Preload or parse the data on startup so charts and metrics render immediately upon opening `[ ⚡ Live Preview ]`.';

    // Deterministic Video Analysis Capabilities Directive (when session contains video attachments)
    final hasAnyVideoAttachment = state.messages.any(
      (m) => m.role == MessageRole.user && m.content.contains('type="video"'),
    );
    if (hasAnyVideoAttachment) {
      agentSystemPrompt = '$agentSystemPrompt\n\n'
          '# 🎬 VIDEO ANALYSIS CAPABILITIES\n'
          '- Attached video files are delivered either as native video streams (with audio) or as chronologically ordered Smart Keyframes labeled with exact timestamps (`Frame #1 (t=0.0s)`, etc.).\n'
          '- Analyze motion progression, visual state changes, UI interactions, hardware setups, and on-screen text across timestamps accurately.\n'
          '- If analyzed via Smart Keyframes (without audio), explicitly base your analysis on visual frames and never fabricate unverified spoken audio.';
    }

    // Deterministic Permanent Context Anchors Injection
    final anchored = state.messages.where((m) => m.isAnchored).toList();
    if (anchored.isNotEmpty) {
      final anchorBuf = StringBuffer();
      anchorBuf.writeln('\n\n# 📌 PERMANENT CONTEXT ANCHORS (NEVER-FORGET CORE INVARIANTS)');
      anchorBuf.writeln('The user has pinned the following immutable items. You MUST strictly remember, preserve, and adhere to them at all times across all conversation turns:');
      for (int i = 0; i < anchored.length; i++) {
        final a = anchored[i];
        final roleLabel = a.role == MessageRole.user ? 'User Directive' : 'Assistant Fact/Decision';
        anchorBuf.writeln('--- [ANCHOR #${i + 1} ($roleLabel)] ---');
        anchorBuf.writeln(a.content.trim());
      }
      anchorBuf.writeln('--- [END PERMANENT CONTEXT ANCHORS] ---\n');
      agentSystemPrompt = '$agentSystemPrompt\n${anchorBuf.toString()}';
    }

    _currentCancelToken = CancelToken();
    await BackgroundLockService.acquire();

    try {
      await _runAgentLoop(
        sessionId: currentSession.id,
        providerType: providerType,
        adapter: adapter,
        systemPrompt: agentSystemPrompt,
        config: config,
        tools: activeTools,
        cancelToken: _currentCancelToken!,
        searchEnginePref: searchEnginePref,
        videoMode: videoMode,
        videoMaxFrames: videoMaxFrames,
        maxIterations: null, // UNBOUNDED: No iteration barrier on autonomous tool calling!
        isDeepResearch: runDeepResearch,
        isShoppingResearch: runShoppingResearch,
      );
    } finally {
      await BackgroundLockService.release();
      _currentCancelToken = null;
    }
  }

  Future<void> _runAgentLoop({
    required String sessionId,
    required ProviderType providerType,
    required BaseLLMAdapter adapter,
    required String systemPrompt,
    required GenerationConfig config,
    required List<AgentTool> tools,
    required CancelToken cancelToken,
    String? searchEnginePref,
    VideoAnalysisMode videoMode = VideoAnalysisMode.auto,
    int videoMaxFrames = AppConstants.defaultVideoKeyframeCount,
    int? maxIterations,
    bool isDeepResearch = false,
    bool isShoppingResearch = false,
  }) async {
    int currentIteration = 0;
    bool forceVideoKeyframesFallback = false;

    while (maxIterations == null || currentIteration < maxIterations) {
      if (cancelToken.isCancelled) {
        state = state.copyWith(isLoading: false, statusText: null);
        return;
      }

      currentIteration++;

      if (isDeepResearch) {
        if (currentIteration == 1) {
          state = state.copyWith(statusText: '🔬 Deep Research (Phase 1/4): Deconstructing vectors & formulating hypotheses...');
        } else if (currentIteration == 2) {
          state = state.copyWith(statusText: '🔬 Deep Research (Phase 2/4): Scraping primary sources & extracting page content (Iteration $currentIteration)...');
        } else if (currentIteration == 3) {
          state = state.copyWith(statusText: '🔬 Deep Research (Phase 3/4): Cross-referencing claims across sources (Iteration $currentIteration)...');
        } else {
          state = state.copyWith(statusText: '🔬 Deep Research (Phase 4/4): Synthesizing comprehensive technical whitepaper (Iteration $currentIteration)...');
        }
      } else if (isShoppingResearch) {
        if (currentIteration == 1) {
          state = state.copyWith(statusText: '🛒 Shopping Intel (Phase 1/4): Identifying product variants & budget criteria...');
        } else if (currentIteration == 2) {
          state = state.copyWith(statusText: '🛒 Shopping Intel (Phase 2/4): Scraping marketplace prices & seller tiers (Iteration $currentIteration)...');
        } else if (currentIteration == 3) {
          state = state.copyWith(statusText: '🛒 Shopping Intel (Phase 3/4): Auditing seller reputation & price anomalies (Iteration $currentIteration)...');
        } else {
          state = state.copyWith(statusText: '🛒 Shopping Intel (Phase 4/4): Compiling comparison matrix & interactive artifact (Iteration $currentIteration)...');
        }
      } else {
        if (currentIteration > 1) {
          state = state.copyWith(statusText: 'Autonomous research loop (Iteration $currentIteration)...');
        }
      }

      final assistantMessageId = const Uuid().v4();
      var assistantContent = '';
      var assistantThinking = '';
      List<ToolCall>? pendingToolCalls;
      int? inputTok;
      int? outputTok;
      int? totalTok;
      int? cachedTok;
      double? hitRate;

      var updatedMessages = [
        ...state.messages,
        ChatMessage(
          id: assistantMessageId,
          sessionId: sessionId,
          role: MessageRole.assistant,
          content: '',
        ),
      ];
      state = state.copyWith(messages: updatedMessages);

      int streamAttempt = 0;
      const int maxStreamAttempts = 4;
      bool streamCompletedSuccessfully = false;
      String? streamFinishReason;
      String lastSavedPartialContent = '';
      String lastSavedPartialThinking = '';

      try {
        while (streamAttempt < maxStreamAttempts && !streamCompletedSuccessfully) {
          if (cancelToken.isCancelled) break;
          streamAttempt++;

          bool attemptedWithNativeVideo = false;
          try {
            final rawHistory = state.messages.sublist(0, state.messages.length - 1);
            final effectiveHistory = _getEffectiveHistoryForAdapter(rawHistory);
            final resolvedVideos = await VideoProcessorService.resolveHistoryVideos(
              history: effectiveHistory,
              sessionId: sessionId,
              providerType: providerType,
              model: config.model,
              mode: videoMode,
              maxFrames: videoMaxFrames,
              forceKeyframesFallback: forceVideoKeyframesFallback,
              onStatus: (s) => state = state.copyWith(statusText: s),
            );
            attemptedWithNativeVideo = resolvedVideos.hasNativeVideo;
            final historyToSend = resolvedVideos.history;

            final stream = await adapter.sendMessageStream(
              history: historyToSend,
              systemPrompt: systemPrompt,
              config: config,
              tools: tools,
              cancelToken: cancelToken,
              sessionId: sessionId,
            );

            await for (final chunk in stream) {
              if (cancelToken.isCancelled) break;

              if (chunk.finishReason != null && chunk.finishReason!.isNotEmpty) {
                streamFinishReason = chunk.finishReason;
              }
              if (chunk.inputTokens != null) inputTok = chunk.inputTokens;
              if (chunk.outputTokens != null) outputTok = chunk.outputTokens;
              if (chunk.totalTokens != null) totalTok = chunk.totalTokens;
              if (chunk.cachedTokens != null) cachedTok = chunk.cachedTokens;
              if (chunk.cacheHitRate != null) hitRate = chunk.cacheHitRate;

              if (chunk.thinkingDelta != null) {
                assistantThinking += chunk.thinkingDelta!;
                final lastIndex = state.messages.length - 1;
                final updatedMsg = state.messages[lastIndex].copyWith(
                  thinkingContent: assistantThinking,
                );
                final copyList = List<ChatMessage>.from(state.messages);
                copyList[lastIndex] = updatedMsg;
                state = state.copyWith(messages: copyList);
              }

              if (chunk.textDelta != null) {
                assistantContent += chunk.textDelta!;
                final lastIndex = state.messages.length - 1;
                final updatedMsg = state.messages[lastIndex].copyWith(
                  content: assistantContent,
                  thinkingContent: assistantThinking.isNotEmpty ? assistantThinking : null,
                );
                final copyList = List<ChatMessage>.from(state.messages);
                copyList[lastIndex] = updatedMsg;
                state = state.copyWith(messages: copyList);
              }

              if (chunk.toolCalls != null && chunk.toolCalls!.isNotEmpty) {
                pendingToolCalls = chunk.toolCalls;
              }
            }

            streamCompletedSuccessfully = true;
          } catch (streamErr) {
            if (cancelToken.isCancelled) break;

            // Hybrid Auto-Fallback: If native video_url was rejected by gateway/model (e.g. 400/413/unsupported),
            // seamlessly fall back to pre-extracted Smart Keyframes and retry immediately.
            if (attemptedWithNativeVideo &&
                !forceVideoKeyframesFallback &&
                VideoProcessorService.isMediaRejectionError(streamErr)) {
              forceVideoKeyframesFallback = true;
              state = state.copyWith(
                statusText: '🎬 Native video unsupported by gateway — falling back to Smart Keyframes...',
              );
              assistantContent = '';
              assistantThinking = '';
              pendingToolCalls = null;
              streamAttempt = (streamAttempt > 0) ? streamAttempt - 1 : 0;
              continue;
            }

            final isNetworkError = streamErr is DioException && (
              streamErr.type == DioExceptionType.connectionTimeout ||
              streamErr.type == DioExceptionType.receiveTimeout ||
              streamErr.type == DioExceptionType.connectionError ||
              streamErr.type == DioExceptionType.unknown
            ) || streamErr.toString().toLowerCase().contains('connection') ||
               streamErr.toString().toLowerCase().contains('socket') ||
               streamErr.toString().toLowerCase().contains('closed') ||
               streamErr.toString().toLowerCase().contains('broken pipe') ||
               streamErr.toString().toLowerCase().contains('reset by peer');

            if (isNetworkError && streamAttempt < maxStreamAttempts) {
              await BackgroundLockService.acquire();
              state = state.copyWith(
                statusText: '⚡ Connection interrupted, auto-reconnecting ($streamAttempt/${maxStreamAttempts - 1})...',
              );
              // Save backup of partial content in case all retries fail
              if (assistantContent.trim().isNotEmpty && lastSavedPartialContent.isEmpty) {
                lastSavedPartialContent = assistantContent;
              }
              if (assistantThinking.trim().isNotEmpty && lastSavedPartialThinking.isEmpty) {
                lastSavedPartialThinking = assistantThinking;
              }
              assistantContent = '';
              assistantThinking = '';
              pendingToolCalls = null;
              await Future.delayed(Duration(milliseconds: 1000 * streamAttempt));
              continue;
            } else {
              // If we exhausted all attempts, restore any previously accumulated partial text
              if (assistantContent.trim().isEmpty && lastSavedPartialContent.isNotEmpty) {
                assistantContent = lastSavedPartialContent;
              }
              if (assistantThinking.trim().isEmpty && lastSavedPartialThinking.isNotEmpty) {
                assistantThinking = lastSavedPartialThinking;
              }
              rethrow;
            }
          }
        }

        final isLengthTruncated = streamFinishReason == 'length' || streamFinishReason == 'max_tokens';

        if (isLengthTruncated) {
          const lengthNotice = '\n\n[⚠️ Token output limit reached during reasoning. Increase \'Max Output\' in Settings to allow the model to complete its answer.]';
          if (assistantContent.isEmpty) {
            assistantContent = '[⚠️ Output truncated: Reasoning model exhausted all output tokens during the thinking phase. Increase \'Max Output\' in Settings to allow the model to finish.]';
          } else if (!assistantContent.contains('[⚠️ Token output limit reached')) {
            assistantContent += lengthNotice;
          }
        } else if (assistantContent.isEmpty && (pendingToolCalls == null || pendingToolCalls.isEmpty)) {
          // Auto-recovery: If the model failed to output an answer or tool call on its first turn,
          // check if this is an inquiry that can be resolved via web search.
          if (currentIteration == 1 && tools.any((t) => t.name == 'web_search')) {
            try {
              final lastUserMsg = state.messages.reversed.firstWhere((m) => m.role == MessageRole.user);
              final userQuery = lastUserMsg.content.trim();
              final isGreeting = RegExp(r'^(?:halo|hai|hi|hello|p|selamat\s+\w+|tes|test|siapa\s+kamu)$', caseSensitive: false).hasMatch(userQuery);
              if (!isGreeting && userQuery.length >= 2) {
                var cleanQuery = userQuery;
                cleanQuery = cleanQuery.replaceAll(RegExp(r'^(?:kalau|gimana\s+kalau|bagaimana\s+kalau|apa\s+itu|jelaskan|terangkan|siapa|info)\s+', caseSensitive: false), '');
                cleanQuery = cleanQuery.replaceAll(RegExp(r'[\?\.!]+$'), '').trim();
                if (cleanQuery.isEmpty) cleanQuery = userQuery;

                pendingToolCalls = [
                  ToolCall(
                    id: 'call_recovery_${DateTime.now().millisecondsSinceEpoch}',
                    name: 'web_search',
                    arguments: {'query': cleanQuery},
                  ),
                ];
              }
            } catch (_) {}
          }

          if (pendingToolCalls == null || pendingToolCalls.isEmpty) {
            if (assistantThinking.isNotEmpty) {
              assistantContent = '[ℹ️ Reasoning completed. The model concluded its thought process without generating an answer body. You may ask a follow-up or increase Max Output in Settings.]';
            } else {
              assistantContent = 'No response received from model. Please verify model identifier or network connectivity.';
            }
          }
        }

        final promptTokEstimate = inputTok ?? _calculateTokens(state.messages.sublist(0, state.messages.length - 1));
        final completionTokEstimate = outputTok ?? ((assistantContent.length + assistantThinking.length) / 3.8).ceil();
        final totalTokEstimate = totalTok ?? (promptTokEstimate + completionTokEstimate);

        final lastIdx = state.messages.length - 1;
        final finalAssistantMsg = state.messages[lastIdx].copyWith(
          content: assistantContent,
          thinkingContent: assistantThinking.isNotEmpty ? assistantThinking : null,
          toolCalls: pendingToolCalls,
          inputTokens: promptTokEstimate,
          outputTokens: completionTokEstimate,
          totalTokens: totalTokEstimate,
          cachedTokens: cachedTok,
          cacheHitRate: hitRate,
        );
        final copyList = List<ChatMessage>.from(state.messages);
        copyList[lastIdx] = finalAssistantMsg;

        await _db.saveMessage(finalAssistantMsg, sessionId);
        await _autoSaveArtifactsToWorkspace(sessionId, assistantContent);

        state = state.copyWith(
          messages: copyList,
          totalEstimatedTokens: _calculateTokens(copyList),
          lastInputTokens: promptTokEstimate,
          lastOutputTokens: completionTokEstimate,
          lastCacheHitRate: hitRate,
        );

        if (cancelToken.isCancelled) {
          state = state.copyWith(isLoading: false, statusText: null);
          return;
        }

        if (pendingToolCalls == null || pendingToolCalls.isEmpty) {
          state = state.copyWith(isLoading: false, statusText: null);
          return;
        }

        for (final toolCall in pendingToolCalls) {
          if (cancelToken.isCancelled) break;

          HapticFeedback.selectionClick();
          state = state.copyWith(statusText: 'Executing ${toolCall.name}...');
          final tool = tools.firstWhere(
            (t) => t.name == toolCall.name,
            orElse: () => throw Exception('Tool ${toolCall.name} not found.'),
          );

          final resultString = await tool.execute(toolCall.arguments);

          if (toolCall.name == 'web_search' && searchEnginePref == 'exa') {
            await _incrementExaCount();
          }
          if (toolCall.name == 'edit_file' || toolCall.name == 'write_file') {
            await refreshWorkspaceFilesCount(sessionId);
          }

          final toolMsg = ChatMessage(
            id: const Uuid().v4(),
            sessionId: sessionId,
            role: MessageRole.tool,
            content: resultString,
            toolCallId: toolCall.id,
            toolCalls: [toolCall],
          );

          await _db.saveMessage(toolMsg, sessionId);
          state = state.copyWith(messages: [...state.messages, toolMsg]);
        }

        state = state.copyWith(statusText: 'Synthesizing response...');
      } catch (e) {
        if (cancelToken.isCancelled) {
          state = state.copyWith(isLoading: false, statusText: null);
          return;
        }

        // Fault-tolerant Partial Response Preservation:
        // If an error occurred (e.g. network disconnect, socket reset on backgrounding),
        // but the assistant had already streamed partial content or thinking,
        // PRESERVE it to SQLite with an inline diagnostic tag instead of discarding!
        if (state.messages.isNotEmpty && state.messages.last.role == MessageRole.assistant) {
          final lastMsg = state.messages.last;
          final hasContent = lastMsg.content.trim().isNotEmpty;
          final hasThinking = lastMsg.thinkingContent != null && lastMsg.thinkingContent!.trim().isNotEmpty;

          if (hasContent || hasThinking) {
            final preservedContent = hasContent
                ? '${lastMsg.content}\n\n[⚠️ Interrupted during streaming • Partial response preserved]'
                : '[⚠️ Interrupted during streaming • Partial reasoning preserved]';
            final preservedMsg = lastMsg.copyWith(
              content: preservedContent,
              totalTokens: _calculateTokens([lastMsg]),
            );
            await _db.saveMessage(preservedMsg, sessionId);
            final copyList = List<ChatMessage>.from(state.messages);
            copyList[copyList.length - 1] = preservedMsg;
            state = state.copyWith(
              messages: copyList,
              totalEstimatedTokens: _calculateTokens(copyList),
            );
          } else if (lastMsg.content.isEmpty && (lastMsg.toolCalls == null || lastMsg.toolCalls!.isEmpty)) {
            // Clean up empty assistant placeholder only if nothing was streamed
            final cleaned = List<ChatMessage>.from(state.messages)..removeLast();
            state = state.copyWith(messages: cleaned);
          }
        }

        String errorMessage;
        if (e is DioException) {
          final statusCode = e.response?.statusCode;
          if (statusCode == 401) {
            errorMessage = 'Authentication Error (401): API Key is invalid or unauthorized. Please verify your API Key in Settings.';
          } else if (statusCode == 403) {
            errorMessage = 'Access Forbidden (403): Your account does not have permission for this model.';
          } else if (statusCode == 404) {
            errorMessage = 'Not Found (404): Model or Gateway Base URL not found. Check Settings.';
          } else if (statusCode == 429) {
            errorMessage = 'Rate Limit (429): Quota exhausted or rate limit reached.';
          } else if (statusCode != null && statusCode >= 500) {
            errorMessage = 'Server Error ($statusCode): Provider service error. Try again later.';
          } else if (e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.receiveTimeout) {
            errorMessage = 'Connection Timeout: Failed to reach server. Check your network.';
          } else {
            errorMessage = 'Network Error: ${e.message ?? e.toString()}';
          }
        } else {
          errorMessage = 'Error: $e';
        }

        state = state.copyWith(
          isLoading: false,
          statusText: null,
          error: errorMessage,
        );
        return;
      }
    }

    state = state.copyWith(
      isLoading: false,
      statusText: null,
      error: 'Reached maximum agent loop iterations ($maxIterations).',
    );
  }

  String exportSessionToMarkdown() {
    final buffer = StringBuffer();
    buffer.writeln('# ${state.currentSession?.title ?? 'Chat Session'}');
    buffer.writeln('**Date**: ${DateTime.now().toIso8601String()}');
    buffer.writeln('**Agent Persona**: ${state.activePreset.name}');
    buffer.writeln('\n---\n');

    for (final msg in state.messages) {
      if (msg.isCompactedCheckpoint) {
        buffer.writeln('### ─── [ SESSION COMPACTED CHECKPOINT ] ───');
        buffer.writeln(msg.checkpointSummary);
        buffer.writeln('\n---\n');
      } else if (msg.role == MessageRole.user) {
        buffer.writeln('### 👤 User');
        buffer.writeln(msg.content);
        buffer.writeln();
      } else if (msg.role == MessageRole.assistant) {
        buffer.writeln('### 🤖 Assistant (${state.activePreset.name})');
        if (msg.thinkingContent != null && msg.thinkingContent!.isNotEmpty) {
          buffer.writeln('> **Thinking Trace:**');
          buffer.writeln('> ${msg.thinkingContent!.replaceAll('\n', '\n> ')}\n');
        }
        buffer.writeln(msg.content);
        if (msg.inputTokens != null || msg.outputTokens != null) {
          buffer.writeln('\n*Telemetry: in: ${msg.inputTokens ?? 0} | out: ${msg.outputTokens ?? 0} | total: ${msg.totalTokens ?? 0}*');
        }
        buffer.writeln('\n---\n');
      } else if (msg.role == MessageRole.tool) {
        // Resolve tool name and arguments with fallback lookup from preceding assistant message
        String toolName = msg.primaryToolName ?? '';
        Map<String, dynamic> toolArgs = msg.primaryToolArguments ?? {};

        if (toolName.isEmpty) {
          final msgIndex = state.messages.indexOf(msg);
          for (int j = msgIndex - 1; j >= 0; j--) {
            final prev = state.messages[j];
            if (prev.role == MessageRole.assistant && prev.toolCalls != null) {
              final match = prev.toolCalls!.firstWhere(
                (tc) => tc.id == msg.toolCallId,
                orElse: () => const ToolCall(id: '', name: '', arguments: {}),
              );
              if (match.name.isNotEmpty) {
                toolName = match.name;
                toolArgs = match.arguments;
                break;
              }
            }
          }
        }

        final rawId = msg.toolCallId ?? 'tool';
        if (toolName.isEmpty) {
          if (rawId.startsWith('web_search') || msg.content.contains('Search results for')) {
            toolName = 'web_search';
          } else if (rawId.startsWith('web_fetch') || msg.content.contains('Fetched URL')) {
            toolName = 'web_fetch';
          } else if (rawId.startsWith('code_interpreter') || msg.content.contains('Console output:') || msg.content.contains('Result:')) {
            toolName = 'code_interpreter';
          } else {
            toolName = rawId;
          }
        }

        buffer.writeln('### 🛠️ Tool: `$toolName`');

        // Command / Input
        if (toolName == 'code_interpreter' && toolArgs.containsKey('code')) {
          buffer.writeln('**Command / Input:**');
          buffer.writeln('```javascript');
          buffer.writeln(toolArgs['code']);
          buffer.writeln('```\n');
        } else if (toolName == 'web_search' && toolArgs.containsKey('query')) {
          buffer.writeln('**Query:** `${toolArgs['query']}`\n');
        } else if (toolName == 'web_fetch' && toolArgs.containsKey('url')) {
          buffer.writeln('**URL:** `${toolArgs['url']}`\n');
        } else if (toolArgs.isNotEmpty) {
          buffer.writeln('**Input:**');
          buffer.writeln('```json');
          buffer.writeln(jsonEncode(toolArgs));
          buffer.writeln('```\n');
        }

        // Output / Result
        buffer.writeln('**Output:**');
        buffer.writeln('```');
        buffer.writeln(msg.content.trim());
        buffer.writeln('```\n');
      }
    }

    return buffer.toString();
  }
}
