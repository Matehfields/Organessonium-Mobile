package com.matehfields.organessonium

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder

class TransferForegroundService : Service() {
    companion object {
        private const val channelId = "organessonium_transfer_progress_v2"
        private const val notificationId = 8301
        private const val actionUpdate = "organessonium.action.UPDATE_TRANSFER_NOTIFICATION"

        private const val extraTitle = "title"
        private const val extraBody = "body"
        private const val extraProgress = "progress"
        private const val extraIndeterminate = "indeterminate"
        private const val timeoutPreferences = "organessonium_transfer_service"
        private const val timeoutPendingKey = "foreground_timeout_pending"

        private var timeoutListener: (() -> Unit)? = null
        private var activeService: TransferForegroundService? = null

        fun show(
            context: Context,
            title: String,
            body: String,
            progress: Int,
            indeterminate: Boolean
        ) {
            activeService?.let { service ->
                service.getSystemService(NotificationManager::class.java).notify(
                    notificationId,
                    service.buildNotification(title, body, progress.coerceIn(0, 100), indeterminate)
                )
                return
            }
            val intent = Intent(context, TransferForegroundService::class.java).apply {
                action = actionUpdate
                putExtra(extraTitle, title)
                putExtra(extraBody, body)
                putExtra(extraProgress, progress.coerceIn(0, 100))
                putExtra(extraIndeterminate, indeterminate)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, TransferForegroundService::class.java))
        }

        fun setTimeoutListener(listener: (() -> Unit)?) {
            timeoutListener = listener
        }

        fun hasPendingTimeout(context: Context): Boolean {
            return context
                .getSharedPreferences(timeoutPreferences, Context.MODE_PRIVATE)
                .getBoolean(timeoutPendingKey, false)
        }

        fun acknowledgeTimeout(context: Context) {
            context
                .getSharedPreferences(timeoutPreferences, Context.MODE_PRIVATE)
                .edit()
                .remove(timeoutPendingKey)
                .apply()
        }
    }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action != actionUpdate) {
            stopServiceAndNotification()
            return START_NOT_STICKY
        }

        val title = intent.getStringExtra(extraTitle)
            ?.takeIf { it.isNotBlank() }
            ?: getString(R.string.transfer_notification_title)
        val body = intent.getStringExtra(extraBody)
            ?.takeIf { it.isNotBlank() }
            ?: getString(R.string.transfer_notification_preparing)
        val progress = intent.getIntExtra(extraProgress, 0).coerceIn(0, 100)
        val indeterminate = intent.getBooleanExtra(extraIndeterminate, progress == 0)

        startForeground(
            notificationId,
            buildNotification(title, body, progress, indeterminate)
        )
        activeService = this
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTimeout(startId: Int, fgsType: Int) {
        getSharedPreferences(timeoutPreferences, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(timeoutPendingKey, true)
            .commit()
        timeoutListener?.invoke()
        stopForegroundNotification()
        stopSelf()
    }

    override fun onDestroy() {
        if (activeService === this) activeService = null
        stopForegroundNotification()
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        getSystemService(NotificationManager::class.java).cancel(7401)
        stopServiceAndNotification()
        super.onTaskRemoved(rootIntent)
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            channelId,
            getString(R.string.transfer_notification_channel_name),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = getString(R.string.transfer_notification_channel_description)
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(
        title: String,
        body: String,
        progress: Int,
        indeterminate: Boolean
    ): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(R.drawable.ic_stat_transfer)
            .setContentTitle(title)
            .setContentText(body)
            .setProgress(100, progress, indeterminate)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(contentIntent)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(
                Notification.FOREGROUND_SERVICE_IMMEDIATE
            )
        }
        return builder.build()
    }

    private fun stopServiceAndNotification() {
        stopForegroundNotification()
        stopSelf()
    }

    private fun stopForegroundNotification() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }
}
