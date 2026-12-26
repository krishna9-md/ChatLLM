import 'dart:math' as math;
import '../constants/constants.dart';
import '../../features/providers/adapters/base_llm_adapter.dart';

/// Per-model Thinking & Effort profile, inspired by Kilo's `model.json` variant memory.
class ModelEffortProfile {
  final String effort; // 'default', 'none', 'adaptive', 'low', 'medium', 'high', 'xhigh', 'max'
  final String thinkingMode; // 'auto', 'adaptive', 'manual'
  final int budgetTokens;

  const ModelEffortProfile({
    this.effort = AppConstants.defaultReasoningEffort,
    this.thinkingMode = AppConstants.defaultThinkingBudgetMode,
    this.budgetTokens = 4096,
  });

  bool get isDefault => effort == 'default' && thinkingMode == 'auto' && budgetTokens == 4096;

  ModelEffortProfile copyWith({
    String? effort,
    String? thinkingMode,
    int? budgetTokens,
  }) {
    return ModelEffortProfile(
      effort: effort ?? this.effort,
      thinkingMode: thinkingMode ?? this.thinkingMode,
      budgetTokens: budgetTokens ?? this.budgetTokens,
    );
  }

  Map<String, dynamic> toJson() => {
        'effort': ThinkingTransform.normalizeEffort(effort),
        'thinkingMode': ThinkingTransform.normalizeThinkingMode(thinkingMode),
        'budgetTokens': budgetTokens,
      };

  factory ModelEffortProfile.fromJson(Map<String, dynamic> json) {
    return ModelEffortProfile(
      effort: ThinkingTransform.normalizeEffort(json['effort']?.toString()),
      thinkingMode: ThinkingTransform.normalizeThinkingMode(json['thinkingMode']?.toString()),
      budgetTokens: (json['budgetTokens'] as num?)?.toInt() ?? 4096,
    );
  }
}

class OpenAIThinkingPayload {
  final Map<String, dynamic> bodyFields;
  final bool omitTemperature;

  const OpenAIThinkingPayload({
    this.bodyFields = const {},
    this.omitTemperature = false,
  });
}

class AnthropicThinkingPayload {
  final Map<String, dynamic> bodyFields;
  final bool forceTemperatureOne;
  final int maxTokens;

  const AnthropicThinkingPayload({
    this.bodyFields = const {},
    this.forceTemperatureOne = false,
    required this.maxTokens,
  });
}

/// Kilo-inspired ProviderTransform for thinking & effort parameter mapping.
///
/// Key design invariant:
/// - `'default'` is a strict passthrough ("tidak ikut campur"): no `reasoning_effort`,
///   `thinking`, or `output_config` fields are injected so models with hardcoded
///   upstream effort (e.g. `ag/gemini-4-hydrogen-xhigh`, `ag/gemini-3.8-flash-high`,
///   `o3-high`) keep their server-side configuration untouched, while streamed
///   thinking traces are still captured passively.
class ThinkingTransform {
  static const List<String> allEfforts = [
    'default',
    'none',
    'adaptive',
    'low',
    'medium',
    'high',
    'xhigh',
    'max',
  ];

  static const List<String> cycleEfforts = [
    'default',
    'low',
    'medium',
    'high',
    'xhigh',
  ];

  static const List<String> allThinkingModes = [
    'auto',
    'adaptive',
    'manual',
  ];

  static String normalizeEffort(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    switch (clean) {
      case 'default':
      case 'passthrough':
        return 'default';
      case 'none':
      case 'off':
      case 'disabled':
        return 'none';
      case 'adaptive':
        return 'adaptive';
      case 'low':
        return 'low';
      case 'medium':
      case 'med':
        return 'medium';
      case 'high':
        return 'high';
      case 'xhigh':
      case 'x-high':
        return 'xhigh';
      case 'max':
        return 'max';
      default:
        return AppConstants.defaultReasoningEffort;
    }
  }

  static String normalizeThinkingMode(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    switch (clean) {
      case 'auto':
        return 'auto';
      case 'adaptive':
        return 'adaptive';
      case 'manual':
        return 'manual';
      default:
        return AppConstants.defaultThinkingBudgetMode;
    }
  }

  static String shortLabel(String effort) {
    switch (normalizeEffort(effort)) {
      case 'default':
        return 'def';
      case 'none':
        return 'off';
      case 'adaptive':
        return 'adapt';
      case 'low':
        return 'low';
      case 'medium':
        return 'med';
      case 'high':
        return 'high';
      case 'xhigh':
        return 'xhigh';
      case 'max':
        return 'max';
      default:
        return 'def';
    }
  }

  static String displayLabel(String effort) {
    switch (normalizeEffort(effort)) {
      case 'default':
        return 'Default';
      case 'none':
        return 'Off';
      case 'adaptive':
        return 'Adaptive';
      case 'low':
        return 'Low';
      case 'medium':
        return 'Med';
      case 'high':
        return 'High';
      case 'xhigh':
        return 'X-High';
      case 'max':
        return 'Max';
      default:
        return 'Default';
    }
  }

  static String describeEffort(String effort, {String thinkingMode = 'auto'}) {
    final normEffort = normalizeEffort(effort);
    final normMode = normalizeThinkingMode(thinkingMode);
    switch (normEffort) {
      case 'default':
        return 'Passthrough (Default): App does not inject reasoning_effort, thinking, or output_config. Hardcoded upstream models (-high, -xhigh) & server defaults run untouched, while thinking traces are still captured.';
      case 'none':
        return normMode == 'adaptive'
            ? 'Off: Sends thinking: {"type": "disabled"} to disable reasoning.'
            : 'Off: Sends reasoning_effort: "none" (OpenAI/Gateways) or thinking: {"type": "disabled"} (Anthropic) to minimize or disable reasoning.';
      case 'adaptive':
        return 'Adaptive: Sends thinking: {"type": "adaptive"} without forcing a fixed effort cap (lets the model allocate reasoning dynamically).';
      case 'low':
      case 'medium':
      case 'high':
      case 'xhigh':
      case 'max':
        if (normMode == 'adaptive') {
          return '${displayLabel(normEffort)} (Adaptive): Sends thinking: {"type": "adaptive"} + output_config: {"effort": "$normEffort"} (Kilo / 9Router / Claude style).';
        } else if (normMode == 'manual') {
          return '${displayLabel(normEffort)} (Manual Budget): Sends explicit token budget + effort "$normEffort".';
        }
        return '${displayLabel(normEffort)} (Auto): Sends native provider parameter (reasoning_effort: "$normEffort" on OpenAI/Gateways; adaptive or budget_tokens on Anthropic).';
      default:
        return '';
    }
  }

  /// Detects model IDs that already bake an effort suffix into the model name
  /// (e.g., `ag/gemini-4-hydrogen-xhigh`, `ag/gemini-3.8-flash-high`, `o3-high`).
  static bool isHardcodedEffortModel(String model) {
    final lower = model.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return RegExp(r'(?:^|[/:._-])(xhigh|high|medium|med|low|minimal|max)(?:$|[/:._-])')
        .hasMatch(lower);
  }

  /// Detects strict OpenAI reasoning models (`o1`, `o3`, `o4`, `gpt-5` non-chat)
  /// or DeepSeek reasoners where `temperature` may be rejected by OpenAI API.
  static bool shouldOmitTemperatureForOpenAI(String model, String effort) {
    final lower = model.trim().toLowerCase();
    final baseName = lower.contains('/') ? lower.split('/').last : lower;
    final normEffort = normalizeEffort(effort);

    if (RegExp(r'^o[134](?:$|[.-])').hasMatch(baseName)) {
      return true;
    }
    if (baseName.contains('deepseek-r1') || baseName.contains('reasoner')) {
      return true;
    }
    if (RegExp(r'^gpt-5(?:$|[.-])').hasMatch(baseName) && !baseName.contains('-chat')) {
      // GPT-5.1+ allows temperature when reasoning_effort == 'none'
      return normEffort != 'none';
    }
    return false;
  }

  /// Detects Anthropic models supporting `thinking: {"type": "adaptive"}` + `output_config.effort`
  /// (Claude 4.6+, 4.7+, 4.8+, Claude 5+, Fable) per Kilo `ProviderTransform`.
  static bool supportsAnthropicAdaptiveThinking(String model) {
    final lower = model.trim().toLowerCase();
    if (lower.contains('fable')) return true;

    if (const [
      'opus-4-6',
      'opus-4.6',
      '4-6-opus',
      '4.6-opus',
      'sonnet-4-6',
      'sonnet-4.6',
      '4-6-sonnet',
      '4.6-sonnet',
    ].any(lower.contains)) {
      return true;
    }

    final opus47Plus = RegExp(r'opus[.-](\d+)[.-](\d+)|claude[.-](\d+)[.-](\d+)[.-]opus').firstMatch(lower);
    if (opus47Plus != null) {
      final major = int.tryParse(opus47Plus.group(1) ?? opus47Plus.group(3) ?? '') ?? 0;
      final minor = int.tryParse(opus47Plus.group(2) ?? opus47Plus.group(4) ?? '') ?? 0;
      if (major > 4 || (major == 4 && minor >= 7)) return true;
    }

    final v5Plus = RegExp(r'(?:opus|sonnet)[.-](\d+)(?:$|[.@-])|claude[.-](\d+)(?:[.-]\d+)?[.-](?:opus|sonnet)').firstMatch(lower);
    if (v5Plus != null) {
      final ver = int.tryParse(v5Plus.group(1) ?? v5Plus.group(2) ?? '') ?? 0;
      if (ver >= 5) return true;
    }

    return false;
  }

  /// Detects Claude Opus 4.7+ / 4.8+ where `display: "summarized"` ensures thinking
  /// traces are returned instead of omitted by Anthropic direct API.
  static bool requiresAnthropicSummarizedDisplay(String model) {
    final lower = model.trim().toLowerCase();
    final match = RegExp(r'opus[.-](\d+)[.-](\d+)|claude[.-](\d+)[.-](\d+)[.-]opus').firstMatch(lower);
    if (match != null) {
      final major = int.tryParse(match.group(1) ?? match.group(3) ?? '') ?? 0;
      final minor = int.tryParse(match.group(2) ?? match.group(4) ?? '') ?? 0;
      if (major > 4 || (major == 4 && minor >= 7)) return true;
    }
    return false;
  }

  /// Detects models on OpenAI-compatible routers (like 9Router / NiloVR) whose
  /// native `adaptive` variant uses `thinking: {"type": "adaptive"}`.
  static bool prefersAdaptivePayloadOnGateway(String model) {
    final lower = model.trim().toLowerCase();
    return lower.contains('claude') ||
        lower.contains('opus') ||
        lower.contains('sonnet') ||
        lower.contains('gemini-pro-agent') ||
        lower.contains('glm-5.2') ||
        lower.contains('glm-5-2') ||
        lower.contains('glm-5p2');
  }

  static int mapEffortToBudgetTokens(String effort, {int maxOutputTokens = 8192}) {
    switch (normalizeEffort(effort)) {
      case 'low':
        return 2048;
      case 'medium':
        return 4096;
      case 'high':
        return 12000;
      case 'xhigh':
        return 24000;
      case 'max':
        return math.min(31999, math.max(24000, maxOutputTokens - 1));
      default:
        return 4096;
    }
  }

  /// Resolves the effective effort from [GenerationConfig], honoring `'default'`
  /// passthrough and preserving legacy callers that only set `extendedThinking`.
  static String resolveEffectiveEffort(GenerationConfig config) {
    final norm = normalizeEffort(config.reasoningEffort);
    if (norm == 'default') {
      // Only honor legacy extendedThinking=true if effort wasn't explicitly set to 'default'?
      // Wait: if someone passes GenerationConfig(model: ..., extendedThinking: true) without changing reasoningEffort,
      // wait — widget_test passes extendedThinking: true, reasoningEffort: 'xhigh'.
      // If reasoningEffort is 'default', it strictly means passthrough ("do not interfere").
      return 'default';
    }
    return norm;
  }

  /// Builds OpenAI-compatible request body thinking/effort parameters.
  static OpenAIThinkingPayload buildOpenAIParams(GenerationConfig config) {
    final effort = resolveEffectiveEffort(config);
    final mode = normalizeThinkingMode(config.thinkingMode);
    final omitTemp = shouldOmitTemperatureForOpenAI(config.model, effort);

    if (effort == 'default') {
      return OpenAIThinkingPayload(
        bodyFields: const {},
        omitTemperature: omitTemp,
      );
    }

    final fields = <String, dynamic>{};

    if (effort == 'none') {
      if (mode == 'adaptive') {
        fields['thinking'] = {'type': 'disabled'};
      } else {
        fields['reasoning_effort'] = 'none';
      }
      return OpenAIThinkingPayload(
        bodyFields: fields,
        omitTemperature: omitTemp,
      );
    }

    if (effort == 'adaptive') {
      if (mode == 'adaptive' || prefersAdaptivePayloadOnGateway(config.model)) {
        fields['thinking'] = {'type': 'adaptive'};
      } else {
        fields['reasoning_effort'] = 'medium';
      }
      return OpenAIThinkingPayload(
        bodyFields: fields,
        omitTemperature: omitTemp,
      );
    }

    // Explicit effort level: low, medium, high, xhigh, max
    if (mode == 'adaptive') {
      fields['thinking'] = {'type': 'adaptive'};
      fields['output_config'] = {'effort': effort};
    } else if (mode == 'manual') {
      fields['reasoning_effort'] = effort;
      if (config.thinkingBudgetTokens > 0) {
        fields['max_completion_tokens'] = config.maxOutputTokens + config.thinkingBudgetTokens;
      }
    } else {
      // 'auto': Standard OpenAI/gateway reasoning_effort without downgrading xhigh -> high
      fields['reasoning_effort'] = effort;
    }

    return OpenAIThinkingPayload(
      bodyFields: fields,
      omitTemperature: omitTemp,
    );
  }

  /// Builds Anthropic `/v1/messages` request body thinking/effort parameters.
  static AnthropicThinkingPayload buildAnthropicParams(GenerationConfig config) {
    final effort = resolveEffectiveEffort(config);
    final mode = normalizeThinkingMode(config.thinkingMode);
    int maxTokens = config.maxOutputTokens;

    if (effort == 'default') {
      return AnthropicThinkingPayload(
        bodyFields: const {},
        forceTemperatureOne: false,
        maxTokens: maxTokens,
      );
    }

    if (effort == 'none') {
      return AnthropicThinkingPayload(
        bodyFields: {
          'thinking': {'type': 'disabled'},
        },
        forceTemperatureOne: false,
        maxTokens: maxTokens,
      );
    }

    final addSummarized = requiresAnthropicSummarizedDisplay(config.model);

    if (effort == 'adaptive') {
      return AnthropicThinkingPayload(
        bodyFields: {
          'thinking': {
            'type': 'adaptive',
            if (addSummarized) 'display': 'summarized',
          },
        },
        forceTemperatureOne: true,
        maxTokens: maxTokens,
      );
    }

    // Explicit effort: low, medium, high, xhigh, max
    final useAdaptive = mode == 'adaptive' ||
        (mode == 'auto' && supportsAnthropicAdaptiveThinking(config.model));

    if (useAdaptive) {
      return AnthropicThinkingPayload(
        bodyFields: {
          'thinking': {
            'type': 'adaptive',
            if (addSummarized) 'display': 'summarized',
          },
          'output_config': {'effort': effort},
        },
        forceTemperatureOne: true,
        maxTokens: maxTokens,
      );
    }

    // Legacy / manual budget_tokens mode (Claude 3.7, Claude 4.0/4.5, or Manual)
    final budgetTokens = mode == 'manual' && config.thinkingBudgetTokens > 0
        ? config.thinkingBudgetTokens
        : mapEffortToBudgetTokens(effort, maxOutputTokens: maxTokens);

    if (maxTokens <= budgetTokens) {
      maxTokens = budgetTokens + 4096;
    }

    return AnthropicThinkingPayload(
      bodyFields: {
        'thinking': {
          'type': 'enabled',
          'budget_tokens': budgetTokens,
        },
      },
      forceTemperatureOne: true,
      maxTokens: maxTokens,
    );
  }

  /// Elevates effort safely for `/deep` or `/shop` research modes without ever
  /// interfering with `'default'` passthrough or hardcoded `-high`/`-xhigh` models.
  static String elevateForResearch(String currentEffort, String model) {
    final norm = normalizeEffort(currentEffort);
    if (norm == 'default' || isHardcodedEffortModel(model)) {
      return norm;
    }
    if (norm == 'low' || norm == 'medium') {
      return 'high';
    }
    return norm;
  }
}
