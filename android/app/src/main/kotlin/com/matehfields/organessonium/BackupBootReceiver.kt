package com.matehfields.organessonium

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.WorkManager

class BackupBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) {
            return
        }
        val enabled = context
            .getSharedPreferences("organessonium_background", Context.MODE_PRIVATE)
            .getBoolean("start_on_boot", false)
        if (!enabled) {
            WorkManager.getInstance(context)
                .cancelUniqueWork("organessonium-gallery-backup-periodic")
        }
    }
}
