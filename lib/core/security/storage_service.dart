import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/constants.dart';
import '../services/thinking_transform.dart';

class SecureStorageService {
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  Future<void> saveApiKey(String key, String value) async {
    final cleanValue = value.trim();
    try {
      await _secureStorage.write(key: key, value: cleanValue);
    } catch (_) {}
    // Also save in SharedPreferences as resilient backup
    await SettingsService.setString('sec_backup_$key', cleanValue);
  }

  Future<String?> getApiKey(String key) async {
    try {
      final value = await _secureStorage.read(key: key);
      if (value != null && value.trim().isNotEmpty) {
        return value.trim();
      }
    } catch (_) {}

    // Resilient fallback from backup if Keystore threw or returned null
    final backup = await SettingsService.getString('sec_backup_$key');
    if (backup != null && backup.trim().isNotEmpty) {
      try {
        await _secureStorage.write(key: key, value: backup.trim());
      } catch (_) {}
      return backup.trim();
    }
    return null;
  }

  Future<void> deleteApiKey(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } catch (_) {}
    await SettingsService.setString('sec_backup_$key', '');
  }
}

class SettingsService {
  static Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  static Future<void> setString(String key, String value) async {
    final prefs = await _prefs;
    await prefs.setString(key, value);
  }

  static Future<String?> getString(String key) async {
    final prefs = await _prefs;
    return prefs.getString(key);
  }

  static Future<void> setBool(String key, bool value) async {
    final prefs = await _prefs;
    await prefs.setBool(key, value);
  }

  static Future<bool> getBool(String key, {bool defaultValue = false}) async {
    final prefs = await _prefs;
    return prefs.getBool(key) ?? defaultValue;
  }

  static Future<void> setInt(String key, int value) async {
    final prefs = await _prefs;
    await prefs.setInt(key, value);
  }

  static Future<int> getInt(String key, {int defaultValue = 0}) async {
    final prefs = await _prefs;
    return prefs.getInt(key) ?? defaultValue;
  }

  static Future<void> setDouble(String key, double value) async {
    final prefs = await _prefs;
    await prefs.setDouble(key, value);
  }

  static Future<double> getDouble(String key, {double defaultValue = 0.7}) async {
    final prefs = await _prefs;
    return prefs.getDouble(key) ?? defaultValue;
  }

  static Future<List<String>> getConfiguredModels() async {
    final raw = await getString(AppConstants.keyConfiguredModels);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final list = decoded.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
          return list;
        }
      } catch (_) {}
    }
    // User-driven: no hardcoded recommendations. Fallback to user's saved active model if present
    final savedModel = await getString(AppConstants.keySelectedModel);
    if (savedModel != null && savedModel.trim().isNotEmpty) {
      return [savedModel.trim()];
    }
    return <String>[];
  }

  static Future<void> saveConfiguredModels(List<String> models) async {
    await setString(AppConstants.keyConfiguredModels, jsonEncode(models));
  }

  /// One-time migration from legacy global `extended_thinking_enabled` + `reasoning_effort='medium'`
  /// to Kilo's per-model passthrough (`default`-first) architecture.
  static Future<void> migrateLegacyEffortIfNeeded() async {
    final alreadyMigrated = await getBool(AppConstants.keyEffortArchMigrated, defaultValue: false);
    if (alreadyMigrated) return;

    final legacyThinkingEnabled = await getBool(AppConstants.keyExtendedThinkingEnabled, defaultValue: false);
    final legacyEffort = await getString(AppConstants.keyReasoningEffort);
    final legacyMode = await getString(AppConstants.keyThinkingBudgetMode);
    final legacyBudget = await getInt(AppConstants.keyThinkingBudgetTokens, defaultValue: 4096);
    final activeModel = (await getString(AppConstants.keySelectedModel))?.trim() ?? '';

    if (!legacyThinkingEnabled) {
      // Legacy user never turned on Thinking overrides -> move to clean passthrough Default
      await setString(AppConstants.keyReasoningEffort, AppConstants.defaultReasoningEffort);
      await setString(AppConstants.keyThinkingBudgetMode, AppConstants.defaultThinkingBudgetMode);
    } else {
      final normEffort = (legacyEffort != null && legacyEffort.isNotEmpty)
          ? ThinkingTransform.normalizeEffort(legacyEffort)
          : 'medium';
      final normMode = (legacyMode == 'manual') ? 'manual' : 'auto';
      await setString(AppConstants.keyReasoningEffort, normEffort);
      await setString(AppConstants.keyThinkingBudgetMode, normMode);

      if (activeModel.isNotEmpty && normEffort != AppConstants.defaultReasoningEffort) {
        final map = await getModelEffortMap();
        map[activeModel] = ModelEffortProfile(
          effort: normEffort,
          thinkingMode: normMode,
          budgetTokens: legacyBudget > 0 ? legacyBudget : 4096,
        );
        await saveModelEffortMap(map);
      }
    }

    await setBool(AppConstants.keyEffortArchMigrated, true);
  }

  static Future<Map<String, ModelEffortProfile>> getModelEffortMap() async {
    final raw = await getString(AppConstants.keyModelEffortMap);
    if (raw == null || raw.trim().isEmpty) return <String, ModelEffortProfile>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final result = <String, ModelEffortProfile>{};
        decoded.forEach((key, value) {
          final modelId = key.toString().trim();
          if (modelId.isEmpty) return;
          if (value is Map) {
            result[modelId] = ModelEffortProfile.fromJson(Map<String, dynamic>.from(value));
          } else if (value is String) {
            result[modelId] = ModelEffortProfile(
              effort: ThinkingTransform.normalizeEffort(value),
            );
          }
        });
        return result;
      }
    } catch (_) {}
    return <String, ModelEffortProfile>{};
  }

  static Future<void> saveModelEffortMap(Map<String, ModelEffortProfile> map) async {
    final serialized = <String, dynamic>{};
    map.forEach((key, profile) {
      if (!profile.isDefault) {
        serialized[key] = profile.toJson();
      }
    });
    await setString(AppConstants.keyModelEffortMap, jsonEncode(serialized));
  }

  /// Retrieves the Thinking & Effort profile for [model].
  /// Any unconfigured model automatically defaults to `'default'` (passthrough).
  static Future<ModelEffortProfile> getEffortProfileForModel(String model) async {
    await migrateLegacyEffortIfNeeded();
    final cleanModel = model.trim();
    final map = await getModelEffortMap();
    if (cleanModel.isNotEmpty && map.containsKey(cleanModel)) {
      return map[cleanModel]!;
    }
    final defaultBudget = await getInt(AppConstants.keyThinkingBudgetTokens, defaultValue: 4096);
    return ModelEffortProfile(
      effort: AppConstants.defaultReasoningEffort,
      thinkingMode: AppConstants.defaultThinkingBudgetMode,
      budgetTokens: defaultBudget > 0 ? defaultBudget : 4096,
    );
  }

  static Future<void> setEffortProfileForModel(String model, ModelEffortProfile profile) async {
    await migrateLegacyEffortIfNeeded();
    final cleanModel = model.trim();
    final normalized = ModelEffortProfile(
      effort: ThinkingTransform.normalizeEffort(profile.effort),
      thinkingMode: ThinkingTransform.normalizeThinkingMode(profile.thinkingMode),
      budgetTokens: profile.budgetTokens > 0 ? profile.budgetTokens : 4096,
    );

    if (cleanModel.isNotEmpty) {
      final map = await getModelEffortMap();
      if (normalized.isDefault) {
        map.remove(cleanModel);
      } else {
        map[cleanModel] = normalized;
      }
      await saveModelEffortMap(map);
    }

    await setString(AppConstants.keyReasoningEffort, normalized.effort);
    await setString(AppConstants.keyThinkingBudgetMode, normalized.thinkingMode);
    await setInt(AppConstants.keyThinkingBudgetTokens, normalized.budgetTokens);
    await setBool(
      AppConstants.keyExtendedThinkingEnabled,
      normalized.effort != 'default' && normalized.effort != 'none',
    );
  }
}
