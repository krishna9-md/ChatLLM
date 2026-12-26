enum ProviderType {
  openAI,
  anthropic,
  customGateway,
}

enum ReasoningEffort {
  defaultEffort, // 'default' - passthrough, do not override upstream/hardcoded model effort
  none,          // 'none' - explicitly turn off thinking/reasoning
  adaptive,      // 'adaptive' - dynamic thinking without fixed effort level
  low,           // 'low'
  medium,        // 'medium'
  high,          // 'high'
  xhigh,         // 'xhigh'
  max,           // 'max'
}

class AppConstants {
  static const String defaultOpenAIBaseUrl = 'https://api.openai.com/v1';
  static const String defaultAnthropicBaseUrl = 'https://api.anthropic.com/v1';
  static const String anthropicVersion = '2023-06-01';

  // Default models
  static const String defaultOpenAIModel = 'gpt-4o';
  static const String defaultAnthropicModel = 'claude-3-7-sonnet-20250219';
  static const String defaultCustomModel = 'deepseek/deepseek-r1';

  // Storage keys
  static const String keyOpenAIApiKey = 'openai_api_key';
  static const String keyAnthropicApiKey = 'anthropic_api_key';
  static const String keyCustomApiKey = 'custom_api_key';
  static const String keyTavilyApiKey = 'tavily_api_key';
  static const String keyExaApiKey = 'exa_api_key';
  static const String keySearchEngine = 'search_engine'; // 'tavily' or 'exa'
  static const String defaultSearchEngine = 'tavily';
  static const String keySearchEffort = 'search_effort'; // 'standard' or 'deep'
  static const String defaultSearchEffort = 'standard';
  static const String keySearchContextMode = 'search_context_mode'; // 'compact', 'balanced', 'full'
  static const String defaultSearchContextMode = 'balanced';
  static const String keyExaRequestCount = 'exa_request_count';
  static const String keyExaCountMonth = 'exa_count_month';
  static const String keyCustomBaseUrl = 'custom_base_url';

  // 9Router Gateway Configuration
  static const String keyNineRouterUrl = 'ninerouter_url';
  static const String keyNineRouterKey = 'ninerouter_key';
  static const String keyUseNineRouterTools = 'use_ninerouter_tools';

  static const String keySelectedProvider = 'selected_provider';
  static const String keySelectedModel = 'selected_model';
  static const String keyConfiguredModels = 'configured_models';
  static const String keyAppTheme = 'app_theme';

  static const List<String> defaultModels = [];

  static const String keySystemPrompt = 'system_prompt';
  static const String keyAgenticEnabled = 'agentic_enabled';
  static const String keyWebSearchEnabled = 'web_search_enabled';
  static const String keyTemperature = 'temperature';

  // Extended Thinking / Reasoning Parameters (Kilo-style Passthrough & Per-Model Variants)
  static const String keyExtendedThinkingEnabled = 'extended_thinking_enabled';
  static const String keyThinkingBudgetMode = 'thinking_budget_mode'; // 'auto', 'adaptive', or 'manual'
  static const String defaultThinkingBudgetMode = 'auto';
  static const String keyThinkingBudgetTokens = 'thinking_budget_tokens'; // e.g. 4096, 16000
  static const String keyReasoningEffort = 'reasoning_effort'; // default, none, adaptive, low, medium, high, xhigh, max
  static const String defaultReasoningEffort = 'default';
  static const String keyModelEffortMap = 'model_effort_map'; // JSON map of modelId -> {effort, thinkingMode, budgetTokens}
  static const String keyEffortArchMigrated = 'effort_arch_migrated_v2';
  static const String keyMaxOutputTokens = 'max_output_tokens'; // e.g. 8192
  static const String keyContextWindowTokens = 'context_window_tokens'; // e.g. 128000, 200000

  // Active Session & Agent Preset
  static const String keyActiveSessionId = 'active_session_id';
  static const String keyActiveAgentPreset = 'active_agent_preset';

  // Hybrid Video Attachment & Analysis Settings
  static const String keyVideoAnalysisMode = 'video_analysis_mode'; // 'auto', 'keyframes', 'native'
  static const String defaultVideoAnalysisMode = 'auto';
  static const String keyVideoKeyframeCount = 'video_keyframe_count'; // 4, 6, 8, 12, 16
  static const int defaultVideoKeyframeCount = 8;
}
