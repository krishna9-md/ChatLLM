import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants/constants.dart';
import '../../core/security/storage_service.dart';
import '../../core/services/backup_service.dart';
import '../../core/services/background_lock_service.dart';
import '../../core/services/thinking_transform.dart';
import '../../core/theme/cli_theme.dart';
import '../agents/models/agent_preset.dart';
import '../tools/web_search_tool.dart';

typedef _CliColors = CliColors;

class SettingsScreen extends StatefulWidget {
  final int initialTabIndex;
  const SettingsScreen({super.key, this.initialTabIndex = 0});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SecureStorageService _secureStorage = SecureStorageService();

  ProviderType _selectedProvider = ProviderType.openAI;
  final TextEditingController _openAiKeyController = TextEditingController();
  final TextEditingController _anthropicKeyController = TextEditingController();
  final TextEditingController _customKeyController = TextEditingController();
  final TextEditingController _tavilyKeyController = TextEditingController();
  final TextEditingController _exaKeyController = TextEditingController();
  final TextEditingController _customBaseUrlController = TextEditingController();
  final TextEditingController _modelController = TextEditingController();
  final TextEditingController _newModelController = TextEditingController();
  final TextEditingController _systemPromptController = TextEditingController();
  final TextEditingController _thinkingBudgetController = TextEditingController();
  final TextEditingController _maxOutputTokensController = TextEditingController();
  final TextEditingController _contextWindowTokensController = TextEditingController();

  List<String> _configuredModels = [];

  bool _obscureOpenAiKey = true;
  bool _obscureAnthropicKey = true;
  bool _obscureCustomKey = true;
  bool _obscureTavilyKey = true;
  bool _obscureExaKey = true;

  String _selectedSearchEngine = 'tavily'; // 'tavily' or 'exa'
  String _selectedSearchEffort = 'standard'; // 'standard' or 'deep'
  String _selectedSearchContextMode = AppConstants.defaultSearchContextMode; // 'compact', 'balanced', 'full'
  String _selectedThemeId = 'default';
  Map<String, dynamic>? _tavilyUsageData;
  bool _loadingTavilyUsage = false;
  int _exaRequestCount = 0;

  bool _agenticEnabled = true;
  bool _webSearchEnabled = true;
  double _temperature = 0.7;

  String _thinkingBudgetMode = AppConstants.defaultThinkingBudgetMode;
  String _reasoningEffort = AppConstants.defaultReasoningEffort;
  Map<String, ModelEffortProfile> _modelEffortMap = {};
  bool _isBatteryOptimized = false;
  bool _hasNotificationPermission = true;
  String _videoAnalysisMode = AppConstants.defaultVideoAnalysisMode;
  int _videoKeyframeCount = AppConstants.defaultVideoKeyframeCount;

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final providerStr = await SettingsService.getString(AppConstants.keySelectedProvider);
    _selectedProvider = ProviderType.values.firstWhere(
      (e) => e.name == providerStr,
      orElse: () => ProviderType.openAI,
    );

    _openAiKeyController.text = (await _secureStorage.getApiKey(AppConstants.keyOpenAIApiKey))?.trim() ?? '';
    _anthropicKeyController.text = (await _secureStorage.getApiKey(AppConstants.keyAnthropicApiKey))?.trim() ?? '';
    _customKeyController.text = (await _secureStorage.getApiKey(AppConstants.keyCustomApiKey))?.trim() ?? '';
    _tavilyKeyController.text = (await _secureStorage.getApiKey(AppConstants.keyTavilyApiKey))?.trim() ?? '';
    _exaKeyController.text = (await _secureStorage.getApiKey(AppConstants.keyExaApiKey))?.trim() ?? '';

    final rawEngine = await SettingsService.getString(AppConstants.keySearchEngine) ?? AppConstants.defaultSearchEngine;
    _selectedSearchEngine = (rawEngine == 'exa') ? 'exa' : 'tavily';
    _selectedSearchEffort = await SettingsService.getString(AppConstants.keySearchEffort) ?? AppConstants.defaultSearchEffort;
    final rawCtxMode = await SettingsService.getString(AppConstants.keySearchContextMode) ?? AppConstants.defaultSearchContextMode;
    _selectedSearchContextMode = (rawCtxMode == 'compact' || rawCtxMode == 'full') ? rawCtxMode : 'balanced';

    _exaRequestCount = await SettingsService.getInt(AppConstants.keyExaRequestCount, defaultValue: 0);
    _customBaseUrlController.text = await SettingsService.getString(AppConstants.keyCustomBaseUrl) ?? '';

    _configuredModels = await SettingsService.getConfiguredModels();
    final savedModel = await SettingsService.getString(AppConstants.keySelectedModel);
    _modelController.text = (savedModel != null && savedModel.trim().isNotEmpty)
        ? savedModel.trim()
        : (_configuredModels.isNotEmpty ? _configuredModels.first : '');

    _systemPromptController.text = await SettingsService.getString(AppConstants.keySystemPrompt) ?? '';

    _agenticEnabled = await SettingsService.getBool(AppConstants.keyAgenticEnabled, defaultValue: true);
    _webSearchEnabled = await SettingsService.getBool(AppConstants.keyWebSearchEnabled, defaultValue: true);
    _temperature = await SettingsService.getDouble(AppConstants.keyTemperature, defaultValue: 0.7);

    await SettingsService.migrateLegacyEffortIfNeeded();
    _modelEffortMap = await SettingsService.getModelEffortMap();
    final activeEffortProfile = await SettingsService.getEffortProfileForModel(_modelController.text.trim());
    _thinkingBudgetMode = activeEffortProfile.thinkingMode;
    _reasoningEffort = activeEffortProfile.effort;
    _thinkingBudgetController.text = activeEffortProfile.budgetTokens.toString();

    _selectedThemeId = await SettingsService.getString(AppConstants.keyAppTheme) ?? 'default';

    final maxOutput = await SettingsService.getInt(AppConstants.keyMaxOutputTokens, defaultValue: 8192);
    _maxOutputTokensController.text = maxOutput.toString();

    final contextWindow = await SettingsService.getInt(AppConstants.keyContextWindowTokens, defaultValue: 128000);
    _contextWindowTokensController.text = contextWindow.toString();

    _configuredModels = await SettingsService.getConfiguredModels();
    final currentModel = _modelController.text.trim();
    if (currentModel.isNotEmpty && !_configuredModels.contains(currentModel)) {
      _configuredModels.insert(0, currentModel);
    }

    final isIgnoring = await BackgroundLockService.isIgnoringBatteryOptimizations();
    _isBatteryOptimized = !isIgnoring;
    _hasNotificationPermission = await BackgroundLockService.hasNotificationPermission();
    _videoAnalysisMode = await SettingsService.getString(AppConstants.keyVideoAnalysisMode) ??
        AppConstants.defaultVideoAnalysisMode;
    _videoKeyframeCount = await SettingsService.getInt(
      AppConstants.keyVideoKeyframeCount,
      defaultValue: AppConstants.defaultVideoKeyframeCount,
    );

    setState(() {
      _isLoading = false;
    });

    if (_tavilyKeyController.text.isNotEmpty) {
      _fetchTavilyUsage(_tavilyKeyController.text.trim());
    }
  }

  Future<void> _fetchTavilyUsage(String key) async {
    if (key.isEmpty) return;
    setState(() => _loadingTavilyUsage = true);
    final data = await WebSearchTool.fetchTavilyUsage(key);
    if (mounted) {
      setState(() {
        _tavilyUsageData = data;
        _loadingTavilyUsage = false;
      });
    }
  }

  Future<void> _saveSettings() async {
    HapticFeedback.lightImpact();

    await SettingsService.setString(AppConstants.keySelectedProvider, _selectedProvider.name);
    await _secureStorage.saveApiKey(AppConstants.keyOpenAIApiKey, _openAiKeyController.text.trim());
    await _secureStorage.saveApiKey(AppConstants.keyAnthropicApiKey, _anthropicKeyController.text.trim());
    await _secureStorage.saveApiKey(AppConstants.keyCustomApiKey, _customKeyController.text.trim());
    await _secureStorage.saveApiKey(AppConstants.keyTavilyApiKey, _tavilyKeyController.text.trim());
    await _secureStorage.saveApiKey(AppConstants.keyExaApiKey, _exaKeyController.text.trim());
    await SettingsService.setString(AppConstants.keySearchEngine, _selectedSearchEngine);
    await SettingsService.setString(AppConstants.keySearchEffort, _selectedSearchEffort);
    await SettingsService.setString(AppConstants.keySearchContextMode, _selectedSearchContextMode);
    await SettingsService.setString(AppConstants.keyCustomBaseUrl, _customBaseUrlController.text.trim());
    await SettingsService.setString(AppConstants.keySelectedModel, _modelController.text.trim());
    await SettingsService.setString(AppConstants.keySystemPrompt, _systemPromptController.text.trim());
    await SettingsService.setBool(AppConstants.keyAgenticEnabled, _agenticEnabled);
    await SettingsService.setBool(AppConstants.keyWebSearchEnabled, _webSearchEnabled);
    await SettingsService.setDouble(AppConstants.keyTemperature, _temperature);

    final budgetInt = int.tryParse(_thinkingBudgetController.text) ?? 4096;
    final profile = ModelEffortProfile(
      effort: _reasoningEffort,
      thinkingMode: _thinkingBudgetMode,
      budgetTokens: budgetInt > 0 ? budgetInt : 4096,
    );
    await SettingsService.setEffortProfileForModel(_modelController.text.trim(), profile);
    _modelEffortMap = await SettingsService.getModelEffortMap();

    final maxOutputInt = int.tryParse(_maxOutputTokensController.text) ?? 8192;
    await SettingsService.setInt(AppConstants.keyMaxOutputTokens, maxOutputInt);

    final contextInt = int.tryParse(_contextWindowTokensController.text) ?? 128000;
    await SettingsService.setInt(AppConstants.keyContextWindowTokens, contextInt);

    await SettingsService.saveConfiguredModels(_configuredModels);
    await SettingsService.setString(AppConstants.keyAppTheme, _selectedThemeId);
    await SettingsService.setString(AppConstants.keyVideoAnalysisMode, _videoAnalysisMode);
    await SettingsService.setInt(AppConstants.keyVideoKeyframeCount, _videoKeyframeCount);
    CliTheme.current = CliTheme.getById(_selectedThemeId);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: _CliColors.surfaceElevated,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: _CliColors.border),
          ),
          content: Row(
            children: [
              Icon(Icons.check_circle_outline, color: _CliColors.accentGreen, size: 16),
              SizedBox(width: 8),
              Text(
                'Settings saved successfully.',
                style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textPrimary),
              ),
            ],
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _openAiKeyController.dispose();
    _anthropicKeyController.dispose();
    _customKeyController.dispose();
    _tavilyKeyController.dispose();
    _exaKeyController.dispose();
    _customBaseUrlController.dispose();
    _modelController.dispose();
    _newModelController.dispose();
    _systemPromptController.dispose();
    _thinkingBudgetController.dispose();
    _maxOutputTokensController.dispose();
    _contextWindowTokensController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: _CliColors.background,
        body: Center(
          child: CircularProgressIndicator(color: _CliColors.accentGreen, strokeWidth: 2),
        ),
      );
    }

    final theme = Theme.of(context);

    return DefaultTabController(
      length: 5,
      initialIndex: widget.initialTabIndex.clamp(0, 4),
      child: Scaffold(
        backgroundColor: _CliColors.background,
        appBar: AppBar(
          backgroundColor: _CliColors.background,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          title: Text(
            'SETTINGS',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 15,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.0,
              color: _CliColors.textPrimary,
            ),
          ),
          actions: [
            IconButton(
              icon: Icon(Icons.check_rounded, color: _CliColors.accentGreen),
              tooltip: 'Save Settings',
              onPressed: _saveSettings,
            ),
            const SizedBox(width: 4),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: _CliColors.accentGreen,
            labelColor: _CliColors.accentGreen,
            unselectedLabelColor: _CliColors.textMuted,
            dividerColor: _CliColors.border,
            indicatorSize: TabBarIndicatorSize.label,
            labelStyle: TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.bold),
            tabs: [
              Tab(text: 'PROVIDERS'),
              Tab(text: 'REASONING'),
              Tab(text: 'TOOLS'),
              Tab(text: 'THEME & PERSONA'),
              Tab(text: 'VAULT & BACKUP'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildProvidersTab(theme),
            _buildReasoningTab(theme),
            _buildToolsTab(theme),
            _buildPersonasTab(theme),
            _buildVaultBackupTab(theme),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: ElevatedButton.icon(
              icon: const Icon(Icons.save_rounded, size: 16),
              label: const Text('SAVE SETTINGS'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _CliColors.surfaceElevated,
                foregroundColor: _CliColors.textPrimary,
                side: BorderSide(color: _CliColors.borderLight),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                textStyle: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  letterSpacing: 0.8,
                ),
              ),
              onPressed: _saveSettings,
            ),
          ),
        ),
      ),
    );
  }

  void _addNewModel(String val) {
    final clean = val.trim();
    if (clean.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      if (!_configuredModels.contains(clean)) {
        _configuredModels.add(clean);
      }
      _modelController.text = clean;
      final savedProfile = _modelEffortMap[clean] ?? const ModelEffortProfile();
      _reasoningEffort = savedProfile.effort;
      _thinkingBudgetMode = savedProfile.thinkingMode;
      _thinkingBudgetController.text = savedProfile.budgetTokens.toString();
      _newModelController.clear();
    });
  }

  // --- Tab 1: Providers & Keys ---
  Widget _buildProvidersTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(14.0),
      children: [
        _buildSectionHeader('ACTIVE LLM GATEWAY'),
        const SizedBox(height: 8),
        SegmentedButton<ProviderType>(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return _CliColors.surfaceElevated;
              }
              return _CliColors.surface;
            }),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return _CliColors.textPrimary;
              }
              return _CliColors.textMuted;
            }),
            side: WidgetStatePropertyAll(BorderSide(color: _CliColors.border)),
          ),
          segments: const [
            ButtonSegment(value: ProviderType.openAI, label: Text('OpenAI')),
            ButtonSegment(value: ProviderType.anthropic, label: Text('Claude')),
            ButtonSegment(value: ProviderType.customGateway, label: Text('Custom')),
          ],
          selected: {_selectedProvider},
          onSelectionChanged: (set) {
            setState(() {
              _selectedProvider = set.first;
            });
          },
        ),
        const SizedBox(height: 16),

        if (_selectedProvider == ProviderType.openAI) ...[
          _buildTextField(
            controller: _openAiKeyController,
            label: 'OpenAI API Key',
            hint: 'sk-...',
            icon: Icons.key_rounded,
            obscure: _obscureOpenAiKey,
            onToggleObscure: () {
              setState(() {
                _obscureOpenAiKey = !_obscureOpenAiKey;
              });
            },
          ),
        ] else if (_selectedProvider == ProviderType.anthropic) ...[
          _buildTextField(
            controller: _anthropicKeyController,
            label: 'Anthropic Claude API Key',
            hint: 'sk-ant-...',
            icon: Icons.key_rounded,
            obscure: _obscureAnthropicKey,
            onToggleObscure: () {
              setState(() {
                _obscureAnthropicKey = !_obscureAnthropicKey;
              });
            },
          ),
        ] else ...[
          _buildTextField(
            controller: _customBaseUrlController,
            label: 'Gateway Base URL',
            hint: 'https://openrouter.ai/api/v1',
            icon: Icons.link_rounded,
          ),
          const SizedBox(height: 10),
          _buildTextField(
            controller: _customKeyController,
            label: 'Gateway API Key',
            hint: 'sk-...',
            icon: Icons.key_rounded,
            obscure: _obscureCustomKey,
            onToggleObscure: () {
              setState(() {
                _obscureCustomKey = !_obscureCustomKey;
              });
            },
          ),
        ],

        const SizedBox(height: 12),
        _buildTextField(
          controller: _modelController,
          label: 'Active Model Identifier',
          hint: 'Enter model ID (e.g. your-model-id)',
          icon: Icons.memory_rounded,
        ),
        const SizedBox(height: 16),
        _buildSectionHeader('CONFIGURED MODELS (${_configuredModels.length})'),
        const SizedBox(height: 6),
        Text(
          'Models available for instant selection via the /model command in chat.',
          style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
        ),
        const SizedBox(height: 10),
        // Model Chips
        if (_configuredModels.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _CliColors.surfaceElevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: _CliColors.border),
            ),
            child: Text(
              'No custom models added yet. Add your preferred model IDs below to enable quick switching.',
              style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
            ),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _configuredModels.map((m) {
              final isActive = _modelController.text.trim() == m;
              return InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _modelController.text = m;
                    final savedProfile = _modelEffortMap[m] ?? const ModelEffortProfile();
                    _reasoningEffort = savedProfile.effort;
                    _thinkingBudgetMode = savedProfile.thinkingMode;
                    _thinkingBudgetController.text = savedProfile.budgetTokens.toString();
                  });
                },
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(
                    color: isActive ? const Color(0x3322C55E) : _CliColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: isActive ? _CliColors.accentGreen : _CliColors.border,
                      width: isActive ? 1.2 : 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isActive) ...[
                        Icon(Icons.check_rounded, size: 12, color: _CliColors.accentGreen),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        m,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                          color: isActive ? _CliColors.accentGreen : _CliColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _configuredModels.remove(m);
                          });
                        },
                        borderRadius: BorderRadius.circular(2),
                        child: Padding(
                          padding: EdgeInsets.all(1.0),
                          child: Icon(Icons.close_rounded, size: 12, color: _CliColors.textMuted),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        const SizedBox(height: 12),
        // Add Model input row
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _newModelController,
                style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Add new model (e.g. your-model-id)',
                  hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                  filled: true,
                  fillColor: _CliColors.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: _CliColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: _CliColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: _CliColors.accentGreen),
                  ),
                ),
                onSubmitted: (val) => _addNewModel(val),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              onPressed: () => _addNewModel(_newModelController.text),
              icon: const Icon(Icons.add_rounded, size: 14),
              label: const Text('Add', style: TextStyle(fontFamily: 'monospace', fontSize: 11)),
              style: ElevatedButton.styleFrom(
                backgroundColor: _CliColors.surfaceElevated,
                foregroundColor: _CliColors.accentGreen,
                side: BorderSide(color: _CliColors.accentGreen, width: 0.8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_configuredModels.isNotEmpty)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _configuredModels.clear();
                  });
                },
                icon: Icon(Icons.delete_sweep_rounded, size: 12, color: _CliColors.accentRed),
                label: Text(
                  'Clear all models',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: _CliColors.accentRed),
                ),
              ),
            ],
          ),
        const SizedBox(height: 12),
        Text(
          'API keys are stored securely on-device in encrypted storage.',
          style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
        ),
      ],
    );
  }

  // --- Tab 2: Intelligence & Reasoning ---
  Widget _buildReasoningTab(ThemeData theme) {
    final activeModel = _modelController.text.trim();
    final isHardcodedModel = ThinkingTransform.isHardcodedEffortModel(activeModel);
    final isPassthroughOrOff = _reasoningEffort == 'default' || _reasoningEffort == 'none';

    return ListView(
      padding: const EdgeInsets.all(14.0),
      children: [
        _buildSectionHeader('PER-MODEL THINKING & EFFORT (KILO ARCHITECTURE)'),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _reasoningEffort == 'default'
                  ? _CliColors.accentCyan.withValues(alpha: 0.45)
                  : _CliColors.accentAmber.withValues(alpha: 0.55),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.memory_rounded,
                    size: 14,
                    color: _CliColors.accentCyan,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      activeModel.isNotEmpty
                          ? 'Model Profile: $activeModel'
                          : 'Global Fallback Profile (no active model)',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _CliColors.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Thinking traces streamed by the server are always captured automatically. Effort variants are saved per model and default to passthrough ("Default") so hardcoded models work untouched.',
                style: TextStyle(
                  fontSize: 11,
                  color: _CliColors.textSecondary,
                  height: 1.35,
                ),
              ),
              if (isHardcodedModel) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _CliColors.accentGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: _CliColors.accentGreen.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    'Detected upstream effort suffix in model ID — "Default" is recommended.',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      color: _CliColors.accentGreen,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 16),
        _buildSectionHeader('EFFORT / VARIANT'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: ThinkingTransform.allEfforts.map((effortVal) {
            final isSelected = _reasoningEffort == effortVal;
            final label = ThinkingTransform.displayLabel(effortVal);
            final accentColor = effortVal == 'default'
                ? _CliColors.accentCyan
                : (effortVal == 'none' ? _CliColors.textSecondary : _CliColors.accentAmber);
            return ChoiceChip(
              label: Text(
                label,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected ? accentColor : _CliColors.textSecondary,
                ),
              ),
              selected: isSelected,
              selectedColor: _CliColors.surfaceElevated,
              backgroundColor: _CliColors.surface,
              side: BorderSide(
                color: isSelected ? accentColor : _CliColors.border,
                width: isSelected ? 1.2 : 0.8,
              ),
              showCheckmark: false,
              onSelected: (_) {
                HapticFeedback.selectionClick();
                setState(() {
                  _reasoningEffort = effortVal;
                });
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        Text(
          ThinkingTransform.describeEffort(_reasoningEffort, thinkingMode: _thinkingBudgetMode),
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            color: _CliColors.textMuted,
            height: 1.35,
          ),
        ),

        if (!isPassthroughOrOff) ...[
          const SizedBox(height: 16),
          _buildSectionHeader('THINKING WIRE FORMAT'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: _CliColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _CliColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Wire Format:',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: _CliColors.textPrimary),
                ),
                DropdownButton<String>(
                  dropdownColor: _CliColors.surfaceElevated,
                  value: ThinkingTransform.normalizeThinkingMode(_thinkingBudgetMode),
                  style: TextStyle(fontFamily: 'monospace', color: _CliColors.textPrimary, fontSize: 12.5),
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(value: 'auto', child: Text('Auto (Provider Native)')),
                    DropdownMenuItem(value: 'adaptive', child: Text('Adaptive (Claude / 9Router)')),
                    DropdownMenuItem(value: 'manual', child: Text('Manual Budget')),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _thinkingBudgetMode = val;
                      });
                    }
                  },
                ),
              ],
            ),
          ),
          if (_thinkingBudgetMode == 'manual') ...[
            const SizedBox(height: 10),
            _buildTextField(
              controller: _thinkingBudgetController,
              label: 'Manual Thinking Budget (tokens)',
              hint: '4096',
              icon: Icons.toll_rounded,
              keyboardType: TextInputType.number,
            ),
          ],
        ],

        const SizedBox(height: 18),
        _buildSectionHeader('TOKEN CONTEXT BUDGETS'),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _contextWindowTokensController,
                label: 'Context Window',
                hint: '128000',
                icon: Icons.storage_rounded,
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildTextField(
                controller: _maxOutputTokensController,
                label: 'Max Output',
                hint: '4096',
                icon: Icons.output_rounded,
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),
        _buildSectionHeader('TEMPERATURE: ${_temperature.toStringAsFixed(2)}'),
        Slider(
          activeColor: _CliColors.accentGreen,
          inactiveColor: _CliColors.border,
          value: _temperature,
          min: 0.0,
          max: 1.0,
          divisions: 20,
          onChanged: (val) {
            setState(() {
              _temperature = val;
            });
          },
        ),
      ],
    );
  }

  // --- Tab 3: Agent Tools & Search ---
  Widget _buildToolsTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(14.0),
      children: [
        _buildSectionHeader('AUTONOMOUS CAPABILITIES'),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _CliColors.border),
          ),
          child: SwitchListTile(
            activeTrackColor: _CliColors.accentGreen,
            activeThumbColor: Colors.white,
            title: Text(
              'Autonomous Tool Loop',
              style: TextStyle(fontFamily: 'monospace', fontSize: 13.5, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
            ),
            subtitle: Text(
              'Allows AI to iteratively query search and read web pages.',
              style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
            ),
            value: _agenticEnabled,
            onChanged: (val) {
              setState(() {
                _agenticEnabled = val;
              });
            },
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _CliColors.border),
          ),
          child: SwitchListTile(
            activeTrackColor: _CliColors.accentGreen,
            activeThumbColor: Colors.white,
            title: Text(
              'Web Search Engine',
              style: TextStyle(fontFamily: 'monospace', fontSize: 13.5, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
            ),
            subtitle: Text(
              'Enable autonomous web research for real-time inquiries.',
              style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
            ),
            value: _webSearchEnabled,
            onChanged: (val) {
              setState(() {
                _webSearchEnabled = val;
              });
            },
          ),
        ),
        if (_webSearchEnabled) ...[
          const SizedBox(height: 16),
          _buildSectionHeader('SEARCH ENGINE PROVIDER'),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return _CliColors.surfaceElevated;
                }
                return _CliColors.surface;
              }),
              foregroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return _CliColors.accentGreen;
                }
                return _CliColors.textMuted;
              }),
              side: WidgetStatePropertyAll(BorderSide(color: _CliColors.border)),
            ),
            segments: const [
              ButtonSegment(value: 'tavily', label: Text('Tavily Search')),
              ButtonSegment(value: 'exa', label: Text('Exa AI')),
            ],
            selected: {_selectedSearchEngine},
            onSelectionChanged: (set) {
              setState(() {
                _selectedSearchEngine = set.first;
              });
            },
          ),
          const SizedBox(height: 16),
          _buildSectionHeader('SEARCH EFFORT (DEPTH)'),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return _CliColors.surfaceElevated;
                }
                return _CliColors.surface;
              }),
              foregroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return _CliColors.accentAmber;
                }
                return _CliColors.textMuted;
              }),
              side: WidgetStatePropertyAll(BorderSide(color: _CliColors.border)),
            ),
            segments: const [
              ButtonSegment(value: 'standard', label: Text('Standard / Fast')),
              ButtonSegment(value: 'deep', label: Text('Deep / Comprehensive')),
            ],
            selected: {_selectedSearchEffort},
            onSelectionChanged: (set) {
              setState(() {
                _selectedSearchEffort = set.first;
              });
            },
          ),
          const SizedBox(height: 6),
          Text(
            _selectedSearchEffort == 'deep'
                ? 'Deep Effort: Tavily advanced (2 credits/query, 3 chunks/source) or Exa neural. Thorough multi-source research.'
                : 'Standard Effort: Tavily basic (1 credit/query) or Exa fast. Fast and budget-friendly.',
            style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted, height: 1.35),
          ),
          const SizedBox(height: 16),
          _buildSectionHeader('SEARCH & FETCH CONTEXT DENSITY'),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return _CliColors.surfaceElevated;
                }
                return _CliColors.surface;
              }),
              foregroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return _CliColors.accentCyan;
                }
                return _CliColors.textMuted;
              }),
              side: WidgetStatePropertyAll(BorderSide(color: _CliColors.border)),
            ),
            segments: const [
              ButtonSegment(value: 'compact', label: Text('Compact')),
              ButtonSegment(value: 'balanced', label: Text('Balanced')),
              ButtonSegment(value: 'full', label: Text('Full / Datasheet')),
            ],
            selected: {_selectedSearchContextMode},
            onSelectionChanged: (set) {
              setState(() {
                _selectedSearchContextMode = set.first;
              });
            },
          ),
          const SizedBox(height: 6),
          Text(
            _selectedSearchContextMode == 'full'
                ? 'Full / Datasheet: Tavily raw_content + up to 10k-12k chars/result, web_fetch 40k chars/chunk + full PDF & in-page query.'
                : (_selectedSearchContextMode == 'compact'
                    ? 'Compact: 800-1,800 chars/result, web_fetch 10k chars/chunk. Saves prompt tokens on narrow limits.'
                    : 'Balanced: 2,400-6,500 chars/result, web_fetch 24k chars/chunk + PDF datasheet & in-page search pagination.'),
            style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted, height: 1.35),
          ),
          const SizedBox(height: 16),
          _buildSectionHeader('SEARCH CREDENTIALS & USAGE TELEMETRY'),
          const SizedBox(height: 8),
          _buildTextField(
            controller: _tavilyKeyController,
            label: 'Tavily Search API Key',
            hint: 'tvly-...',
            icon: Icons.travel_explore_rounded,
            obscure: _obscureTavilyKey,
            onToggleObscure: () {
              setState(() {
                _obscureTavilyKey = !_obscureTavilyKey;
              });
            },
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _CliColors.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: _CliColors.border),
            ),
            child: Row(
              children: [
                Icon(Icons.speed_rounded, color: _CliColors.accentGreen, size: 15),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _loadingTavilyUsage
                        ? 'Checking live Tavily quota...'
                        : (_tavilyUsageData != null
                            ? 'Tavily Quota: ${_tavilyUsageData!['usage']?['current'] ?? _tavilyUsageData!['key']?['current_usage'] ?? 'Active'} / ${_tavilyUsageData!['usage']?['limit'] ?? _tavilyUsageData!['key']?['plan_limit'] ?? '1,000'} requests (Free Tier)'
                            : 'Tavily Free Tier: 1,000 requests/month'),
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textSecondary),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.refresh_rounded, size: 14, color: _CliColors.textMuted),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  tooltip: 'Refresh live usage',
                  onPressed: () {
                    _fetchTavilyUsage(_tavilyKeyController.text.trim());
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _buildTextField(
            controller: _exaKeyController,
            label: 'Exa AI API Key',
            hint: '...',
            icon: Icons.hub_outlined,
            obscure: _obscureExaKey,
            onToggleObscure: () {
              setState(() {
                _obscureExaKey = !_obscureExaKey;
              });
            },
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _CliColors.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: _CliColors.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.hub_outlined, color: Color(0xFF38BDF8), size: 15),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Exa AI Tracker: $_exaRequestCount requests used this month (402 balance guard active)',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textSecondary),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.restart_alt_rounded, size: 14, color: _CliColors.textMuted),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  tooltip: 'Reset monthly counter',
                  onPressed: () async {
                    await SettingsService.setInt(AppConstants.keyExaRequestCount, 0);
                    setState(() {
                      _exaRequestCount = 0;
                    });
                  },
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _CliColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.bolt_rounded, color: _CliColors.accentGreen, size: 16),
                  SizedBox(width: 6),
                  Text(
                    'Direct Web Extraction Active',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: _CliColors.textPrimary,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 4),
              Text(
                'Full page URLs in user prompts are fetched and converted directly to Markdown without lossy truncation.',
                style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary, height: 1.3),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildSectionHeader('VIDEO ANALYSIS ENGINE (HYBRID)'),
        const SizedBox(height: 8),
        _buildVideoAnalysisConfigCard(),
        const SizedBox(height: 16),
        _buildSectionHeader('BACKGROUND STREAMING & WAKELOCK (TERMUX MODE)'),
        const SizedBox(height: 8),
        _buildNotificationPermissionTile(),
        const SizedBox(height: 8),
        _buildBackgroundOptimizationTile(),
        const SizedBox(height: 8),
        _buildTermuxWakeLockTile(),
      ],
    );
  }

  Widget _buildVideoAnalysisConfigCard() {
    String modeDescription;
    switch (_videoAnalysisMode) {
      case 'keyframes':
        modeDescription =
            'Keyframes Only: Extracts $_videoKeyframeCount evenly spaced JPEG frames with timestamps. 100% compatible with Claude, GPT-4o, Gemini & all proxies.';
        break;
      case 'native':
        modeDescription =
            'Native Video: Forces direct MP4 stream passthrough (with audio) & auto-compresses large clips to 480p. Auto-falls back to keyframes if rejected (Anthropic always uses keyframes).';
        break;
      case 'auto':
      default:
        modeDescription =
            'Hybrid Auto (Recommended): Uses Native MP4 passthrough (with audio) for Gemini/Qwen-VL models, Smart Keyframes for Claude/GPT-4o, with instant auto-fallback if gateway rejects video.';
        break;
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _CliColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _CliColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.movie_rounded, color: Color(0xFFA78BFA), size: 17),
              const SizedBox(width: 8),
              Text(
                'Video Routing Strategy',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: _CliColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return _CliColors.surfaceElevated;
                  }
                  return _CliColors.background;
                }),
                foregroundColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return const Color(0xFFA78BFA);
                  }
                  return _CliColors.textMuted;
                }),
                side: WidgetStatePropertyAll(BorderSide(color: _CliColors.border)),
              ),
              segments: const [
                ButtonSegment(value: 'auto', label: Text('Auto', style: TextStyle(fontFamily: 'monospace', fontSize: 11))),
                ButtonSegment(value: 'keyframes', label: Text('Keyframes', style: TextStyle(fontFamily: 'monospace', fontSize: 11))),
                ButtonSegment(value: 'native', label: Text('Native', style: TextStyle(fontFamily: 'monospace', fontSize: 11))),
              ],
              selected: {_videoAnalysisMode},
              onSelectionChanged: (set) {
                HapticFeedback.selectionClick();
                setState(() => _videoAnalysisMode = set.first);
              },
            ),
          ),
          const SizedBox(height: 8),
          Text(
            modeDescription,
            style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: _CliColors.textSecondary, height: 1.35),
          ),
          const SizedBox(height: 12),
          Text(
            'SMART KEYFRAMES PER VIDEO ($_videoKeyframeCount frames)',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10.5,
              fontWeight: FontWeight.bold,
              color: _CliColors.textMuted,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [4, 6, 8, 12, 16].map((count) {
              final selected = _videoKeyframeCount == count;
              return ChoiceChip(
                label: Text(
                  '${count}f',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                    color: selected ? Colors.black : _CliColors.textPrimary,
                  ),
                ),
                selected: selected,
                selectedColor: const Color(0xFFA78BFA),
                backgroundColor: _CliColors.background,
                side: BorderSide(color: selected ? const Color(0xFFA78BFA) : _CliColors.border),
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  setState(() => _videoKeyframeCount = count);
                },
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationPermissionTile() {
    return Container(
      decoration: BoxDecoration(
        color: _CliColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: !_hasNotificationPermission
              ? _CliColors.accentAmber.withValues(alpha: 0.6)
              : _CliColors.border,
        ),
      ),
      child: ListTile(
        leading: Icon(
          !_hasNotificationPermission ? Icons.notifications_off_rounded : Icons.notifications_active_rounded,
          color: !_hasNotificationPermission ? _CliColors.accentAmber : _CliColors.accentGreen,
          size: 22,
        ),
        title: Text(
          !_hasNotificationPermission ? 'Notification Permission: Required' : 'Notification Permission: Granted',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12.5,
            fontWeight: FontWeight.bold,
            color: _CliColors.textPrimary,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3.0),
          child: Text(
            !_hasNotificationPermission
                ? 'Required on Android 13+ so the background streaming service stays alive and is not killed by the OS when minimized.'
                : 'Granted. Ongoing foreground notifications can be posted safely to keep background TCP sockets open.',
            style: TextStyle(fontSize: 11, color: _CliColors.textSecondary, height: 1.3),
          ),
        ),
        trailing: !_hasNotificationPermission
            ? ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _CliColors.accentAmber,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () async {
                  HapticFeedback.selectionClick();
                  final granted = await BackgroundLockService.requestNotificationPermission();
                  setState(() => _hasNotificationPermission = granted);
                },
                child: const Text('Grant', style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold)),
              )
            : Icon(Icons.check_circle_rounded, color: _CliColors.accentGreen, size: 20),
      ),
    );
  }

  Widget _buildTermuxWakeLockTile() {
    return ValueListenableBuilder<bool>(
      valueListenable: BackgroundLockService.persistentWakeLockNotifier,
      builder: (context, isHeld, _) {
        return Container(
          decoration: BoxDecoration(
            color: isHeld ? const Color(0x18F59E0B) : _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isHeld ? _CliColors.accentAmber : _CliColors.border,
              width: isHeld ? 1.2 : 0.8,
            ),
          ),
          child: ListTile(
            leading: Icon(
              Icons.bolt_rounded,
              color: isHeld ? _CliColors.accentAmber : _CliColors.textMuted,
              size: 22,
            ),
            title: Text(
              isHeld ? 'Persistent WakeLock (Termux Mode): Active' : 'Persistent WakeLock (Termux Mode): Disabled',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: isHeld ? _CliColors.accentAmber : _CliColors.textPrimary,
              ),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 3.0),
              child: Text(
                isHeld
                    ? 'CPU and low-latency WiFi locks are continuously held. Background streaming is 100% immune to OS freezer. Tap "Release WakeLock" in status bar notification or toggle off here.'
                    : 'Holds CPU and low-latency WiFi lock indefinitely so minimized app never experiences "Connection Interrupted". Uses more battery while active.',
                style: TextStyle(fontSize: 11, color: _CliColors.textSecondary, height: 1.3),
              ),
            ),
            trailing: Switch(
              value: isHeld,
              activeThumbColor: _CliColors.accentAmber,
              onChanged: (val) async {
                HapticFeedback.selectionClick();
                if (isHeld) {
                  await BackgroundLockService.releasePersistentWakeLock();
                } else {
                  if (!_hasNotificationPermission) {
                    final granted = await BackgroundLockService.requestNotificationPermission();
                    setState(() => _hasNotificationPermission = granted);
                  }
                  await BackgroundLockService.acquirePersistentWakeLock();
                }
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildBackgroundOptimizationTile() {
    return Container(
      decoration: BoxDecoration(
        color: _CliColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: _isBatteryOptimized
              ? _CliColors.accentAmber.withValues(alpha: 0.6)
              : _CliColors.border,
        ),
      ),
      child: ListTile(
        leading: Icon(
          _isBatteryOptimized ? Icons.battery_alert_rounded : Icons.battery_charging_full_rounded,
          color: _isBatteryOptimized ? _CliColors.accentAmber : _CliColors.accentGreen,
          size: 22,
        ),
        title: Text(
          _isBatteryOptimized ? 'Background Streaming: Restricted' : 'Background Streaming: Unrestricted',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12.5,
            fontWeight: FontWeight.bold,
            color: _CliColors.textPrimary,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3.0),
          child: Text(
            _isBatteryOptimized
                ? 'Android battery saver may disconnect streaming sockets when minimized. Tap Exempt to allow uninterrupted background generation.'
                : 'ChatLLM is exempt from battery saver. Network connections stay active indefinitely even when minimized.',
            style: TextStyle(fontSize: 11, color: _CliColors.textSecondary, height: 1.3),
          ),
        ),
        trailing: _isBatteryOptimized
            ? ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _CliColors.accentAmber,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () async {
                  HapticFeedback.selectionClick();
                  await BackgroundLockService.requestIgnoreBatteryOptimizations();
                  final ignoring = await BackgroundLockService.isIgnoringBatteryOptimizations();
                  setState(() => _isBatteryOptimized = !ignoring);
                },
                child: const Text('Exempt', style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.bold)),
              )
            : Icon(Icons.check_circle_rounded, color: _CliColors.accentGreen, size: 20),
      ),
    );
  }

  // --- Tab 4: Agent Personas & Theme ---
  Widget _buildPersonasTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(14.0),
      children: [
        _buildSectionHeader('TERMINAL CLI THEMES'),
        const SizedBox(height: 6),
        Text(
          'Select an authentic developer terminal palette (Dracula, Nord, Monokai, Solarized, Cyber Neon, etc.)',
          style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
        ),
        const SizedBox(height: 10),
        ...CliTheme.allThemes.map((t) {
          final isSelected = t.id == _selectedThemeId;
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
              color: isSelected ? t.surfaceElevated : t.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected ? t.accentGreen : t.border,
                width: isSelected ? 1.4 : 0.8,
              ),
            ),
            child: ListTile(
              dense: true,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _selectedThemeId = t.id;
                  CliTheme.current = t;
                });
              },
              leading: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: t.background,
                  shape: BoxShape.circle,
                  border: Border.all(color: t.border, width: 1.5),
                ),
                child: Center(
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: t.accentGreen,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              title: Row(
                children: [
                  Text(
                    t.name,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isSelected ? t.accentGreen : t.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildThemeDot(t.background, border: t.border),
                      const SizedBox(width: 4),
                      _buildThemeDot(t.surface),
                      const SizedBox(width: 4),
                      _buildThemeDot(t.accentGreen),
                      const SizedBox(width: 4),
                      _buildThemeDot(t.accentAmber),
                      const SizedBox(width: 4),
                      _buildThemeDot(t.accentCyan),
                      const SizedBox(width: 4),
                      _buildThemeDot(t.accentPurple),
                    ],
                  ),
                ],
              ),
              subtitle: Text(
                t.description,
                style: TextStyle(fontSize: 11, color: t.textMuted),
              ),
            ),
          );
        }),
        const SizedBox(height: 16),
        _buildSectionHeader('BUILT-IN PRESETS'),
        const SizedBox(height: 8),
        ...AgentPreset.defaultPresets.map((preset) {
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
              color: _CliColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _CliColors.border),
            ),
            child: ListTile(
              dense: true,
              leading: Icon(preset.icon, color: _CliColors.textSecondary, size: 18),
              title: Text(
                preset.name,
                style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 13, color: _CliColors.textPrimary),
              ),
              subtitle: Text(
                preset.description,
                style: TextStyle(fontSize: 11, color: _CliColors.textMuted),
              ),
            ),
          );
        }),
        const SizedBox(height: 16),
        _buildSectionHeader('SYSTEM PROMPT OVERRIDE'),
        const SizedBox(height: 8),
        TextField(
          controller: _systemPromptController,
          maxLines: 4,
          style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: _CliColors.textPrimary),
          decoration: InputDecoration(
            hintText: 'Leave empty to use active persona prompt...',
            hintStyle: TextStyle(color: _CliColors.textMuted, fontSize: 11.5),
            filled: true,
            fillColor: _CliColors.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: _CliColors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: _CliColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: _CliColors.borderLight),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 11,
        fontWeight: FontWeight.bold,
        color: _CliColors.textMuted,
        letterSpacing: 0.9,
      ),
    );
  }

  Widget _buildThemeDot(Color color, {Color? border}) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: border != null ? Border.all(color: border, width: 0.8) : null,
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    bool obscure = false,
    VoidCallback? onToggleObscure,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: _CliColors.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: _CliColors.textSecondary, fontSize: 12),
        hintText: hint,
        hintStyle: TextStyle(color: _CliColors.textMuted, fontSize: 11),
        prefixIcon: Icon(icon, color: _CliColors.textSecondary, size: 16),
        suffixIcon: onToggleObscure != null
            ? IconButton(
                icon: Icon(
                  obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  size: 16,
                  color: _CliColors.textMuted,
                ),
                onPressed: onToggleObscure,
              )
            : null,
        filled: true,
        fillColor: _CliColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: _CliColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: _CliColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: _CliColors.borderLight),
        ),
      ),
    );
  }

  // --- 5. Vault & Backup Tab ---
  Widget _buildVaultBackupTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildSectionHeader('LOCAL VAULT & ZERO-ACCOUNT BACKUP'),
        const SizedBox(height: 8),

        // Info Banner
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _CliColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.shield_outlined, size: 16, color: _CliColors.accentGreen),
                  SizedBox(width: 8),
                  Text(
                    '100% Client-Side Privacy',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textPrimary,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 6),
              Text(
                'No servers, no tracking, and no external accounts. Export your complete chat history, sessions, and telemetry into a portable local archive. Protect your sensitive API keys with an AES-256-GCM Master Password vault.',
                style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 1. Export Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _CliColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.file_download_outlined, size: 16, color: _CliColors.accentGreen),
                  SizedBox(width: 8),
                  Text(
                    'Export Local Backup',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Create a standalone backup archive. By default, API keys are sanitized (stripped) for safe sharing. Optionally encrypt with a Master Password to safely back up API keys.',
                style: TextStyle(fontSize: 11, color: _CliColors.textMuted, height: 1.35),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.download_rounded, size: 15),
                  label: const Text('EXPORT BACKUP ARCHIVE'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _CliColors.surfaceElevated,
                    foregroundColor: _CliColors.accentGreen,
                    side: const BorderSide(color: Color(0x6622C55E)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    textStyle: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  onPressed: _showExportDialog,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. Restore Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _CliColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _CliColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.file_upload_outlined, size: 16, color: _CliColors.accentAmber),
                  SizedBox(width: 8),
                  Text(
                    'Restore from Backup',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Restore chat history and settings from a .json or .chatllm file. Supports both Merge (append to current chats) and Replace All (clean restore) modes.',
                style: TextStyle(fontSize: 11, color: _CliColors.textMuted, height: 1.35),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.upload_file_rounded, size: 15),
                  label: const Text('RESTORE FROM BACKUP FILE'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _CliColors.surfaceElevated,
                    foregroundColor: _CliColors.accentAmber,
                    side: const BorderSide(color: Color(0x66F59E0B)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    textStyle: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  onPressed: _handleRestoreFlow,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _showExportDialog() {
    HapticFeedback.selectionClick();
    bool includeKeys = false;
    final passwordController = TextEditingController();
    bool obscurePassword = true;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: _CliColors.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: _CliColors.border),
              ),
              title: Row(
                children: [
                  Icon(Icons.lock_outline_rounded, size: 18, color: _CliColors.accentGreen),
                  SizedBox(width: 8),
                  Text(
                    'Export Local Backup',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 14, color: _CliColors.textPrimary),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Includes all sessions, chat turns, token telemetry, and current app settings.',
                      style: TextStyle(fontSize: 12, color: _CliColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: _CliColors.accentGreen,
                      title: Text(
                        'Include API Keys in Backup',
                        style: TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                      ),
                      subtitle: Text(
                        'Requires setting a Master Password to lock with AES-256 encryption.',
                        style: TextStyle(fontSize: 10.5, color: _CliColors.textMuted),
                      ),
                      value: includeKeys,
                      onChanged: (val) {
                        setDialogState(() => includeKeys = val);
                      },
                    ),
                    if (includeKeys) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: passwordController,
                        obscureText: obscurePassword,
                        style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: _CliColors.textPrimary),
                        decoration: InputDecoration(
                          labelText: 'Master Password',
                          labelStyle: TextStyle(color: _CliColors.textSecondary, fontSize: 12),
                          hintText: 'Enter password to encrypt vault',
                          hintStyle: TextStyle(color: _CliColors.textMuted, fontSize: 11),
                          prefixIcon: Icon(Icons.key_rounded, size: 16, color: _CliColors.accentGreen),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                              size: 16,
                              color: _CliColors.textMuted,
                            ),
                            onPressed: () {
                              setDialogState(() => obscurePassword = !obscurePassword);
                            },
                          ),
                          filled: true,
                          fillColor: _CliColors.surface,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: _CliColors.border)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: _CliColors.border)),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: _CliColors.accentGreen)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Cancel', style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _CliColors.accentGreen,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () async {
                    if (includeKeys && passwordController.text.trim().isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Please provide a master password to encrypt API keys.')),
                      );
                      return;
                    }
                    Navigator.pop(ctx);
                    await _performExport(
                      includeKeys: includeKeys,
                      password: includeKeys ? passwordController.text.trim() : null,
                    );
                  },
                  child: const Text('Export', style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showTerminalProgressDialog(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: _CliColors.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: _CliColors.border),
          ),
          content: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: _CliColors.accentGreen,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: _CliColors.accentGreen,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        message,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: _CliColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _performExport({required bool includeKeys, String? password}) async {
    _showTerminalProgressDialog(
      context,
      title: 'EXPORTING BACKUP',
      message: 'Compiling records & encrypting vault...',
    );

    try {
      final backupService = BackupService();
      final jsonContent = await backupService.exportBackup(
        includeApiKeys: includeKeys,
        masterPassword: password,
      );

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'chatllm_backup_$timestamp.json';
      final bytes = Uint8List.fromList(utf8.encode(jsonContent));
      final sizeKb = (bytes.lengthInBytes / 1024).toStringAsFixed(1);

      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }

      if (!mounted) return;

      showModalBottomSheet(
        context: context,
        backgroundColor: _CliColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          side: BorderSide(color: _CliColors.border),
        ),
        builder: (ctx) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14.0, horizontal: 16.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 32,
                      height: 3,
                      decoration: BoxDecoration(
                        color: _CliColors.borderLight,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'EXPORT BACKUP VAULT (.json)',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                      color: _CliColors.accentGreen,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$fileName • ~$sizeKb KB',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: _CliColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _CliColors.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _CliColors.border),
                      ),
                      child: Icon(Icons.folder_open_rounded, color: _CliColors.accentGreen, size: 20),
                    ),
                    title: Text(
                      'Save to Device / Folder',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                    ),
                    subtitle: Text(
                      'Direct save to Downloads/Documents (No zip/ZArchiver)',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      try {
                        final savedUri = await FilePicker.saveFile(
                          fileName: fileName,
                          bytes: bytes,
                          mimeType: 'application/json',
                          dialogTitle: 'Save ChatLLM Backup',
                        );
                        if (savedUri != null && mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Backup archive saved successfully to device.'),
                              backgroundColor: _CliColors.accentGreen,
                            ),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Failed to save backup: $e'), backgroundColor: Colors.red),
                          );
                        }
                      }
                    },
                  ),
                  Divider(color: _CliColors.border, height: 16),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _CliColors.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _CliColors.border),
                      ),
                      child: Icon(Icons.share_outlined, color: _CliColors.accentAmber, size: 20),
                    ),
                    title: Text(
                      'Share Archive via Apps',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                    ),
                    subtitle: Text(
                      'Send .json backup to Google Drive, Telegram, etc.',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      try {
                        final tempDir = await getTemporaryDirectory();
                        final file = File('${tempDir.path}/$fileName');
                        await file.writeAsString(jsonContent);
                        await SharePlus.instance.share(ShareParams(
                          files: [XFile(file.path, mimeType: 'application/json')],
                          subject: 'ChatLLM Backup $timestamp',
                        ));
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Failed to share backup: $e'), backgroundColor: Colors.red),
                          );
                        }
                      }
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to export backup: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _handleRestoreFlow() async {
    HapticFeedback.selectionClick();
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'chatllm'],
      );

      if (result.isEmpty || result.first.path == null) return;

      final file = File(result.first.path!);
      final fileSize = await file.length();

      // Show brief inspection progress for large archives (>2MB)
      if (fileSize > 2 * 1024 * 1024 && mounted) {
        _showTerminalProgressDialog(
          context,
          title: 'INSPECTING ARCHIVE',
          message: 'Reading ${(fileSize / (1024 * 1024)).toStringAsFixed(1)} MB backup...',
        );
      }

      final content = await file.readAsString();
      final inspection = await BackupService.inspectBackupAsync(content);

      if (fileSize > 2 * 1024 * 1024 && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }

      if (!mounted) return;

      String? password;
      if (inspection.isEncrypted) {
        password = await _promptMasterPasswordDialog();
        if (password == null || password.trim().isEmpty) return;
      }

      if (!mounted) return;

      final replaceAll = await _promptRestoreModeDialog(inspection);
      if (replaceAll == null) return;

      if (!mounted) return;

      // Show terminal progress dialog with loading animation during restore
      _showTerminalProgressDialog(
        context,
        title: 'RESTORING DATABASE',
        message: 'Decrypting vault & writing records... Please wait.',
      );

      final backupService = BackupService();
      await backupService.restoreBackup(
        jsonContent: content,
        masterPassword: password,
        replaceAll: replaceAll,
      );

      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop(); // Dismiss progress dialog
        await _loadSettings();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Restore complete! (${replaceAll ? 'Replaced' : 'Merged'})'),
            backgroundColor: _CliColors.accentGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop(); // Ensure progress dialog dismissed
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<String?> _promptMasterPasswordDialog() async {
    final passwordController = TextEditingController();
    bool obscure = true;

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: _CliColors.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: _CliColors.border),
              ),
              title: Row(
                children: [
                  Icon(Icons.lock_rounded, size: 18, color: _CliColors.accentAmber),
                  SizedBox(width: 8),
                  Text(
                    'Encrypted Vault',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 14, color: _CliColors.textPrimary),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'This backup archive is locked with AES-256 encryption. Enter the Master Password to decrypt and restore:',
                    style: TextStyle(fontSize: 12, color: _CliColors.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passwordController,
                    obscureText: obscure,
                    style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: _CliColors.textPrimary),
                    decoration: InputDecoration(
                      labelText: 'Master Password',
                      prefixIcon: Icon(Icons.key_rounded, size: 16, color: _CliColors.accentAmber),
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                          size: 16,
                          color: _CliColors.textMuted,
                        ),
                        onPressed: () {
                          setDialogState(() => obscure = !obscure);
                        },
                      ),
                      filled: true,
                      fillColor: _CliColors.surface,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: _CliColors.border)),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, null),
                  child: Text('Cancel', style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: _CliColors.accentAmber, foregroundColor: Colors.black),
                  onPressed: () => Navigator.pop(ctx, passwordController.text.trim()),
                  child: const Text('Unlock', style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<bool?> _promptRestoreModeDialog(BackupInspection inspection) async {
    return showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: _CliColors.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: _CliColors.border),
          ),
          title: Text(
            'Select Restore Strategy',
            style: TextStyle(fontFamily: 'monospace', fontSize: 14, color: _CliColors.textPrimary),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!inspection.isEncrypted && inspection.sessionCount != null)
                Text(
                  'Archive contains ${inspection.sessionCount} sessions and ${inspection.messageCount} messages.',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.accentGreen),
                ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.call_merge_rounded, color: _CliColors.accentGreen, size: 20),
                title: Text('Merge / Append', style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, fontWeight: FontWeight.bold, color: _CliColors.textPrimary)),
                subtitle: Text('Keeps existing sessions on this device and appends the backup data.', style: TextStyle(fontSize: 10.5, color: _CliColors.textMuted)),
                onTap: () => Navigator.pop(ctx, false),
              ),
              Divider(color: _CliColors.border, height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_sweep_rounded, color: _CliColors.accentAmber, size: 20),
                title: Text('Replace All', style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, fontWeight: FontWeight.bold, color: _CliColors.accentAmber)),
                subtitle: Text('Clears all existing local chats and completely restores the backup state.', style: TextStyle(fontSize: 10.5, color: _CliColors.textMuted)),
                onTap: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: Text('Cancel', style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted)),
            ),
          ],
        );
      },
    );
  }
}
