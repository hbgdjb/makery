package com.dshmobile.modelruntime.download

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import com.dshmobile.modelruntime.Logs
import com.dshmobile.modelruntime.ModelRuntimeHolder
import java.util.Locale

/**
 * Foreground service for the single active model download.
 *
 * It owns only the notification/wake-lock lifecycle; ModelManager owns the
 * actual download and persists state independently so a process kill leaves a
 * resumable paused job behind.
 */
class ModelDownloadService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null
    private val handler = Handler(Looper.getMainLooper())
    private var currentModelId: String? = null
    private var stopped = false
    private var foregroundStopped = false
    private var lastNotifyAt = 0L

    private val listener: (Map<String, Any?>) -> Unit = { event ->
        val id = event["modelId"] as? String
        if (id != null && id == currentModelId) {
            when (event["type"]) {
                "download.progress" -> updateFromProgress(event)
                "download.state" -> updateFromState(event)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        createChannel()
        startForegroundCompat("准备下载模型", 0, null, null)
        runCatching { ModelRuntimeHolder.get(this).events.addListener(listener) }
            .onFailure { Logs.w("service cannot attach manager: ${it.message}", it) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val modelId = intent?.getStringExtra(EXTRA_MODEL_ID)
        if (modelId.isNullOrBlank()) {
            stopSelf()
            return START_NOT_STICKY
        }
        currentModelId = modelId
        when (intent.action) {
            ACTION_START -> {
                acquireWakeLock()
                updateNotification("准备下载", 0, null, null)
            }
            ACTION_PAUSE -> {
                runCatching { ModelRuntimeHolder.get(this).pause(modelId) }
                updateNotification("已暂停", 0, "继续", "取消")
            }
            ACTION_RESUME -> {
                acquireWakeLock()
                runCatching { ModelRuntimeHolder.get(this).resume(modelId) }
                updateNotification("准备继续", 0, null, null)
            }
            ACTION_CANCEL -> {
                runCatching { ModelRuntimeHolder.get(this).cancel(modelId) }
                finishSoon("已取消")
            }
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        releaseWakeLock()
        runCatching { ModelRuntimeHolder.peek()?.events?.removeListener(listener) }
        stopForegroundCompat()
        super.onDestroy()
    }

    override fun onTimeout(startId: Int) {
        val modelId = currentModelId ?: return
        Logs.w("dataSync foreground timeout for $modelId")
        runCatching { ModelRuntimeHolder.get(this).pause(modelId) }
        updateNotification("下载超时，已暂停", 0, "继续", "取消")
        finishSoon(null)
    }

    private fun updateFromProgress(event: Map<String, Any?>) {
        val stage = event["stage"] as? String
        val received = (event["receivedBytes"] as? Number)?.toLong() ?: 0L
        val total = (event["totalBytes"] as? Number)?.toLong() ?: 0L
        val speed = (event["speedBps"] as? Number)?.toLong() ?: 0L
        val percent = if (total > 0) ((received * 100) / total).toInt().coerceIn(0, 100) else 0
        val now = System.currentTimeMillis()
        if (stage != "verifying" && now - lastNotifyAt < NOTIFY_INTERVAL_MS) {
            return
        }
        lastNotifyAt = now
        val text = when (stage) {
            "verifying" -> "校验中 $percent%"
            else -> buildString {
                append("$percent%")
                if (speed > 0) append(" · ").append(speedText(speed))
            }
        }
        val actions = when (stage) {
            "verifying" -> null to null
            else -> "暂停" to "取消"
        }
        updateNotification(text, percent, actions.first, actions.second)
    }

    private fun updateFromState(event: Map<String, Any?>) {
        when (event["stage"] as? String) {
            "ready" -> finishSoon("下载完成，已校验")
            "failed" -> finishSoon("下载失败：${event["errorMessage"] ?: "未知错误"}")
            "paused" -> {
                releaseWakeLock()
                updateNotification("已暂停", 0, "继续", "取消")
            }
            "idle" -> finishSoon("已取消")
            "queued", "downloading" -> updateNotification("正在下载", 0, "暂停", "取消")
        }
    }

    private fun finishSoon(text: String?) {
        releaseWakeLock()
        if (text != null) updateNotification(text, 0, null, null)
        if (stopped) return
        stopped = true
        stopForegroundCompat()
        handler.postDelayed({ stopSelf() }, 1_200)
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = power.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "dsh-mobile:model-download",
        ).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "模型下载",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply { description = "本地模型下载进度" },
            )
        }
    }

    private fun startForegroundCompat(
        text: String,
        percent: Int,
        positive: String?,
        negative: String?,
    ) {
        val notification = buildNotification(text, percent, positive, negative)
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        } else {
            0
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, type)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        foregroundStopped = false
    }

    private fun stopForegroundCompat() {
        if (foregroundStopped) return
        foregroundStopped = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun updateNotification(
        text: String,
        percent: Int,
        positive: String?,
        negative: String?,
    ) {
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, buildNotification(text, percent, positive, negative))
    }

    private fun buildNotification(
        text: String,
        percent: Int,
        positive: String?,
        negative: String?,
    ): Notification {
        val launch = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val contentIntent = launch?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setContentTitle("DSH 本地模型")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .apply {
                if (percent in 1..99) setProgress(100, percent, false)
                if (contentIntent != null) setContentIntent(contentIntent)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                }
                positive?.let { label ->
                    val (action, icon) = when (label) {
                        "继续" -> ACTION_RESUME to android.R.drawable.ic_media_play
                        else -> ACTION_PAUSE to android.R.drawable.ic_media_pause
                    }
                    addAction(
                        Notification.Action.Builder(
                            icon,
                            label,
                            actionIntent(action, 1),
                        ).build(),
                    )
                }
                negative?.let { label ->
                    addAction(
                        Notification.Action.Builder(
                            android.R.drawable.ic_menu_close_clear_cancel,
                            label,
                            actionIntent(ACTION_CANCEL, 2),
                        ).build(),
                    )
                }
            }
        return builder.build()
    }

    private fun actionIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, ModelDownloadService::class.java).apply {
            this.action = action
            putExtra(EXTRA_MODEL_ID, currentModelId)
        }
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun speedText(bytesPerSecond: Long): String {
        val mb = bytesPerSecond / (1024.0 * 1024.0)
        return if (mb >= 1) {
            String.format(Locale.US, "%.1f MB/s", mb)
        } else {
            String.format(Locale.US, "%d KB/s", bytesPerSecond / 1024)
        }
    }

    companion object {
        private const val CHANNEL_ID = "dsh_model_download"
        private const val NOTIFICATION_ID = 4202
        private const val NOTIFY_INTERVAL_MS = 1_000L
        private const val EXTRA_MODEL_ID = "modelId"
        private const val ACTION_START = "com.dshmobile.modelruntime.START"
        private const val ACTION_PAUSE = "com.dshmobile.modelruntime.PAUSE"
        private const val ACTION_RESUME = "com.dshmobile.modelruntime.RESUME"
        private const val ACTION_CANCEL = "com.dshmobile.modelruntime.CANCEL"

        fun start(context: Context, modelId: String) {
            val intent = Intent(context, ModelDownloadService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_MODEL_ID, modelId)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ModelDownloadService::class.java))
        }
    }
}
