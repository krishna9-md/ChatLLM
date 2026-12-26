package com.chatllm.chat_llm

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "chatllm/background_lock"
    private val REQUEST_CODE_NOTIFICATION = 9001
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var methodChannel: MethodChannel? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
        wakeLock = powerManager?.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "ChatLLM:StreamingWakeLock"
        )?.apply {
            setReferenceCounted(false)
        }

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel

        // Listen for notification action clicks from StreamingService (e.g. user taps "Release WakeLock" in status bar)
        StreamingService.onStateChangedListener = { isPersistentActive ->
            runOnUiThread {
                channel.invokeMethod("onPersistentWakeLockChanged", isPersistentActive)
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireLock" -> {
                    try {
                        val timeout = call.argument<Long>("timeoutMs") ?: (10 * 60 * 1000L) // 10 mins safety
                        if (wakeLock?.isHeld != true) {
                            wakeLock?.acquire(timeout)
                        }
                        // Start native Android Foreground Service with Activity context to inherit foreground privileges
                        StreamingService.start(this, timeout)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("WAKELOCK_ERROR", e.message, null)
                    }
                }
                "releaseLock" -> {
                    try {
                        // Only release Activity-level lock if persistent Termux mode is NOT active
                        if (!StreamingService.isPersistentWakeLockActive) {
                            if (wakeLock?.isHeld == true) {
                                wakeLock?.release()
                            }
                        }
                        StreamingService.stop(applicationContext)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("WAKELOCK_ERROR", e.message, null)
                    }
                }
                "isHeld" -> {
                    val held = (wakeLock?.isHeld == true) ||
                            StreamingService.isPersistentWakeLockActive ||
                            StreamingService.isStreamingLockActive
                    result.success(held)
                }
                "acquirePersistentWakeLock" -> {
                    try {
                        if (wakeLock?.isHeld != true) {
                            wakeLock?.acquire(24 * 60 * 60 * 1000L) // 24h
                        }
                        StreamingService.startPersistent(this)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("PERSISTENT_WAKELOCK_ERROR", e.message, null)
                    }
                }
                "releasePersistentWakeLock" -> {
                    try {
                        if (wakeLock?.isHeld == true) {
                            wakeLock?.release()
                        }
                        StreamingService.stopPersistent(applicationContext)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("PERSISTENT_WAKELOCK_ERROR", e.message, null)
                    }
                }
                "isPersistentWakeLockHeld" -> {
                    result.success(StreamingService.isPersistentWakeLockActive)
                }
                "hasNotificationPermission" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val granted = checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                            result.success(granted)
                        } else {
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.success(true)
                    }
                }
                "requestNotificationPermission" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val granted = checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                            if (granted) {
                                result.success(true)
                            } else {
                                pendingPermissionResult = result
                                requestPermissions(
                                    arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),
                                    REQUEST_CODE_NOTIFICATION
                                )
                            }
                        } else {
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.error("NOTIFICATION_PERMISSION_ERROR", e.message, null)
                    }
                }
                "isIgnoringBatteryOptimizations" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                            result.success(pm?.isIgnoringBatteryOptimizations(packageName) == true)
                        } else {
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "requestIgnoreBatteryOptimizations" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                            val isIgnoring = pm?.isIgnoringBatteryOptimizations(packageName) == true
                            if (!isIgnoring) {
                                val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                                startActivity(intent)
                            }
                            result.success(true)
                        } else {
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.error("BATTERY_OPT_ERROR", e.message, null)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        val videoChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chatllm/video_processor")
        videoChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "inspectAndExtractKeyframes" -> {
                    val videoPath = call.argument<String>("videoPath") ?: ""
                    val outputDir = call.argument<String>("outputDir") ?: ""
                    val maxFrames = call.argument<Int>("maxFrames") ?: 8
                    val maxDimension = call.argument<Int>("maxDimension") ?: 768
                    val quality = call.argument<Int>("quality") ?: 72
                    VideoProcessor.inspectAndExtractKeyframes(
                        videoPath = videoPath,
                        outputDir = outputDir,
                        maxFrames = maxFrames,
                        maxDimension = maxDimension,
                        quality = quality,
                        result = result
                    )
                }
                "compressVideo" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    val targetHeight = call.argument<Int>("targetHeight") ?: 480
                    val videoBitrate = call.argument<Int>("videoBitrate") ?: 1_100_000
                    VideoProcessor.compressVideo(
                        context = applicationContext,
                        inputPath = inputPath,
                        outputPath = outputPath,
                        targetHeight = targetHeight,
                        videoBitrate = videoBitrate,
                        result = result
                    )
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_NOTIFICATION) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    override fun onDestroy() {
        try {
            if (!StreamingService.isPersistentWakeLockActive) {
                if (wakeLock?.isHeld == true) {
                    wakeLock?.release()
                }
                StreamingService.stop(applicationContext)
            }
        } catch (_: Exception) {}
        StreamingService.onStateChangedListener = null
        super.onDestroy()
    }
}
