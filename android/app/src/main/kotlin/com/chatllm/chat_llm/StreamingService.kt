package com.chatllm.chat_llm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

class StreamingService : Service() {
    companion object {
        private const val TAG = "ChatLLM:Streaming"
        const val CHANNEL_ID = "chatllm_streaming_channel"
        const val NOTIFICATION_ID = 1001

        const val ACTION_START = "com.chatllm.ACTION_START_STREAMING"
        const val ACTION_STOP = "com.chatllm.ACTION_STOP_STREAMING"
        const val ACTION_START_PERSISTENT = "com.chatllm.ACTION_START_PERSISTENT"
        const val ACTION_STOP_PERSISTENT = "com.chatllm.ACTION_STOP_PERSISTENT"
        const val EXTRA_TIMEOUT_MS = "timeoutMs"

        @Volatile
        var isPersistentWakeLockActive: Boolean = false
            private set

        @Volatile
        var isStreamingLockActive: Boolean = false
            private set

        var onStateChangedListener: ((Boolean) -> Unit)? = null

        fun start(context: Context, timeoutMs: Long = 10 * 60 * 1000L) {
            try {
                val intent = Intent(context, StreamingService::class.java).apply {
                    action = ACTION_START
                    putExtra(EXTRA_TIMEOUT_MS, timeoutMs)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed to start StreamingService", e)
            }
        }

        fun stop(context: Context) {
            // Only stop if persistent mode is NOT active!
            if (isPersistentWakeLockActive) {
                Log.d(TAG, "Streaming turn ended, but Persistent WakeLock (Termux mode) remains held.")
                isStreamingLockActive = false
                return
            }

            try {
                val intent = Intent(context, StreamingService::class.java).apply {
                    action = ACTION_STOP
                }
                context.startService(intent)
            } catch (e: Exception) {
                Log.e(TAG, "Failed to stop StreamingService", e)
            }
        }

        fun startPersistent(context: Context) {
            try {
                isPersistentWakeLockActive = true
                val intent = Intent(context, StreamingService::class.java).apply {
                    action = ACTION_START_PERSISTENT
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                onStateChangedListener?.invoke(true)
            } catch (e: Exception) {
                Log.e(TAG, "Failed to start Persistent WakeLock", e)
            }
        }

        fun stopPersistent(context: Context) {
            try {
                isPersistentWakeLockActive = false
                val intent = Intent(context, StreamingService::class.java).apply {
                    action = ACTION_STOP_PERSISTENT
                }
                context.startService(intent)
                onStateChangedListener?.invoke(false)
            } catch (e: Exception) {
                Log.e(TAG, "Failed to stop Persistent WakeLock", e)
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        try {
            createNotificationChannel()
        } catch (e: Exception) {
            Log.e(TAG, "Error in onCreate", e)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action

        if (action == ACTION_STOP_PERSISTENT) {
            isPersistentWakeLockActive = false
            onStateChangedListener?.invoke(false)
            // If streaming is also not running, tear down everything
            if (!isStreamingLockActive) {
                releaseLocks()
                stopForegroundAndSelf()
                return START_NOT_STICKY
            } else {
                // Downgrade back to normal streaming notification
                val notification = buildNotification(isPersistent = false)
                engageForeground(notification)
                return START_STICKY
            }
        }

        if (action == ACTION_STOP) {
            isStreamingLockActive = false
            // If persistent mode is held, do NOT tear down!
            if (isPersistentWakeLockActive) {
                val notification = buildNotification(isPersistent = true)
                engageForeground(notification)
                return START_STICKY
            }

            releaseLocks()
            stopForegroundAndSelf()
            return START_NOT_STICKY
        }

        if (action == ACTION_START_PERSISTENT) {
            isPersistentWakeLockActive = true
            onStateChangedListener?.invoke(true)
            val notification = buildNotification(isPersistent = true)
            engageForeground(notification)
            // Persistent lock holds without timeout (safety 24h)
            acquireLocks(24 * 60 * 60 * 1000L)
            return START_STICKY
        }

        // Default: ACTION_START (Normal streaming turn)
        isStreamingLockActive = true
        val timeoutMs = intent?.getLongExtra(EXTRA_TIMEOUT_MS, 10 * 60 * 1000L) ?: (10 * 60 * 1000L)
        val isPersistent = isPersistentWakeLockActive
        val notification = buildNotification(isPersistent = isPersistent)
        engageForeground(notification)

        if (isPersistent) {
            acquireLocks(24 * 60 * 60 * 1000L)
        } else {
            acquireLocks(timeoutMs)
        }
        return START_STICKY
    }

    private fun stopForegroundAndSelf() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {}
        stopSelf()
    }

    private fun engageForeground(notification: Notification) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.w(TAG, "startForeground with type failed, trying standard startForeground", e)
            try {
                startForeground(NOTIFICATION_ID, notification)
            } catch (_: Exception) {}
        }
    }

    private fun buildNotification(isPersistent: Boolean): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
        )

        val iconRes = android.R.drawable.stat_notify_sync

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(iconRes)
            .setOngoing(true)
            .setAutoCancel(false)
            .setContentIntent(pendingIntent)

        if (isPersistent) {
            builder
                .setContentTitle("ChatLLM WakeLock (Termux Mode)")
                .setContentText("Background connection & streaming protected.")

            // Add [ Release WakeLock ] action button directly in notification drawer
            val releaseIntent = Intent(this, StreamingService::class.java).apply {
                action = ACTION_STOP_PERSISTENT
            }
            val releasePendingIntent = PendingIntent.getService(
                this,
                101,
                releaseIntent,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
            )

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT_WATCH) {
                val action = Notification.Action.Builder(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "Release WakeLock",
                    releasePendingIntent
                ).build()
                builder.addAction(action)
            } else {
                @Suppress("DEPRECATION")
                builder.addAction(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "Release WakeLock",
                    releasePendingIntent
                )
            }
        } else {
            builder
                .setContentTitle("ChatLLM Streaming")
                .setContentText("Continuous AI generation active in background...")
        }

        return builder.build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ChatLLM Background Generation",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps connection alive and prevents Android OS freeze while minimized"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            manager?.createNotificationChannel(channel)
        }
    }

    private fun acquireLocks(timeoutMs: Long) {
        // 1. Partial WakeLock: Keeps CPU running and prevents Linux cgroup freezer
        try {
            if (wakeLock == null) {
                val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = powerManager?.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "ChatLLM:StreamingWakeLock"
                )?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld != true) {
                wakeLock?.acquire(timeoutMs)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to acquire WakeLock", e)
        }

        // 2. High-Performance / Low-Latency WiFi Lock: Keeps WiFi transceiver active
        try {
            if (wifiLock == null) {
                val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                val lockMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wifiManager?.createWifiLock(
                    lockMode,
                    "ChatLLM:StreamingWifiLock"
                )?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wifiLock?.isHeld != true) {
                wifiLock?.acquire()
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to acquire WifiLock", e)
        }
    }

    private fun releaseLocks() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
        try {
            if (wifiLock?.isHeld == true) {
                wifiLock?.release()
            }
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        releaseLocks()
        super.onDestroy()
    }
}
