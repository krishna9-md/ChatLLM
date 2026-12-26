import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Service to acquire and release Android Partial WakeLock and Termux-style Persistent WakeLock.
/// Prevents Android OS from freezing the process (cgroup v2 freezer) and dropping
/// active SSE TCP sockets when the user minimizes the app.
class BackgroundLockService {
  static const MethodChannel _channel = MethodChannel('chatllm/background_lock');

  static bool get isSupportedPlatform => !kIsWeb && Platform.isAndroid;

  static final ValueNotifier<bool> persistentWakeLockNotifier = ValueNotifier<bool>(false);
  static bool _initialized = false;

  /// Initializes MethodChannel listener for native notification actions
  static void initialize() {
    if (_initialized || !isSupportedPlatform) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPersistentWakeLockChanged') {
        final val = call.arguments == true;
        persistentWakeLockNotifier.value = val;
      }
    });
    // Check initial state
    isPersistentWakeLockHeld().then((held) {
      persistentWakeLockNotifier.value = held;
    });
  }

  /// Acquires a partial wake lock to keep CPU and networking alive during streaming.
  /// Default safety timeout is 10 minutes to guarantee battery protection.
  static Future<bool> acquire({Duration timeout = const Duration(minutes: 10)}) async {
    if (!isSupportedPlatform) return false;
    try {
      final res = await _channel.invokeMethod<bool>('acquireLock', {
        'timeoutMs': timeout.inMilliseconds,
      });
      return res ?? false;
    } catch (e) {
      debugPrint('[BackgroundLockService] acquireLock failed: $e');
      return false;
    }
  }

  /// Releases the partial wake lock immediately after streaming completes or cancels.
  static Future<bool> release() async {
    if (!isSupportedPlatform) return false;
    try {
      final res = await _channel.invokeMethod<bool>('releaseLock');
      return res ?? false;
    } catch (e) {
      debugPrint('[BackgroundLockService] releaseLock failed: $e');
      return false;
    }
  }

  /// Acquires Termux-style Persistent WakeLock that holds CPU & low-latency WiFi indefinitely
  /// until explicitly released by the user in app or via status bar notification.
  static Future<bool> acquirePersistentWakeLock() async {
    if (!isSupportedPlatform) return false;
    try {
      final res = await _channel.invokeMethod<bool>('acquirePersistentWakeLock');
      final success = res ?? false;
      if (success) {
        persistentWakeLockNotifier.value = true;
      }
      return success;
    } catch (e) {
      debugPrint('[BackgroundLockService] acquirePersistentWakeLock failed: $e');
      return false;
    }
  }

  /// Releases Termux-style Persistent WakeLock.
  static Future<bool> releasePersistentWakeLock() async {
    if (!isSupportedPlatform) return false;
    try {
      final res = await _channel.invokeMethod<bool>('releasePersistentWakeLock');
      final success = res ?? false;
      if (success) {
        persistentWakeLockNotifier.value = false;
      }
      return success;
    } catch (e) {
      debugPrint('[BackgroundLockService] releasePersistentWakeLock failed: $e');
      return false;
    }
  }

  /// Checks if Termux-style Persistent WakeLock is currently active.
  static Future<bool> isPersistentWakeLockHeld() async {
    if (!isSupportedPlatform) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isPersistentWakeLockHeld');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Checks if wake lock (either streaming or persistent) is currently held.
  static Future<bool> isHeld() async {
    if (!isSupportedPlatform) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isHeld');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Checks whether runtime notification permission (POST_NOTIFICATIONS) is granted on Android 13+.
  static Future<bool> hasNotificationPermission() async {
    if (!isSupportedPlatform) return true;
    try {
      final res = await _channel.invokeMethod<bool>('hasNotificationPermission');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Prompts Android OS runtime permission dialog for POST_NOTIFICATIONS (Android 13+).
  static Future<bool> requestNotificationPermission() async {
    if (!isSupportedPlatform) return true;
    try {
      final res = await _channel.invokeMethod<bool>('requestNotificationPermission');
      return res ?? false;
    } catch (e) {
      debugPrint('[BackgroundLockService] requestNotificationPermission failed: $e');
      return false;
    }
  }

  /// Checks if ChatLLM is exempt from Android OS battery optimization (Doze mode).
  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!isSupportedPlatform) return true;
    try {
      final res = await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Prompts Android OS dialog to exempt ChatLLM from battery optimization
  /// so network sockets remain 100% uninterrupted when minimized.
  static Future<bool> requestIgnoreBatteryOptimizations() async {
    if (!isSupportedPlatform) return false;
    try {
      final res = await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }
}
