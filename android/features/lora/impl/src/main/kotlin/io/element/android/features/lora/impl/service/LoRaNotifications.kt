/*
 * GSEC (LORA-PHASE2): LoRa notifications (spec §11.2): the ongoing one of the connection service (channel
 * gsec_lora_service, low importance, "Disconnect" action, tap opens the LoRa tab) and one per received message (channel
 * gsec_lora_messages, extra lora_conversation = conversation id, tap opens that LoRa conversation).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.service

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.element.android.features.gsecextras.api.GsecExtraOpenRequests
import io.element.android.features.lora.impl.R
import io.element.android.libraries.gseccore.LoRaEngineEvent

class LoRaNotifications(private val context: Context) {
    private val nm: NotificationManager? get() = context.getSystemService(NotificationManager::class.java)

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = nm ?: return
        if (nm.getNotificationChannel(SERVICE_CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(SERVICE_CHANNEL_ID, context.getString(R.string.gsec_lora_service_channel), NotificationManager.IMPORTANCE_LOW).apply {
                    setShowBadge(false)
                }
            )
        }
        if (nm.getNotificationChannel(MESSAGES_CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(MESSAGES_CHANNEL_ID, context.getString(R.string.gsec_lora_messages_channel), NotificationManager.IMPORTANCE_HIGH)
            )
        }
    }

    private fun openIntent(conversationId: String?, requestCode: Int): PendingIntent? {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(GsecExtraOpenRequests.EXTRA_OPEN_TAB, true)
            if (conversationId != null) putExtra(GsecExtraOpenRequests.EXTRA_CONVERSATION, conversationId)
        } ?: return null
        return PendingIntent.getActivity(context, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    fun serviceNotification(deviceName: String?, connected: Boolean): Notification {
        ensureChannels()
        val name = deviceName ?: "LoRa"
        val text = context.getString(if (connected) R.string.gsec_lora_service_connected else R.string.gsec_lora_service_connecting, name)
        val disconnect = PendingIntent.getService(
            context,
            1,
            Intent(context, LoRaConnectionService::class.java).setAction(LoRaConnectionService.ACTION_DISCONNECT),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(context, SERVICE_CHANNEL_ID)
            .setSmallIcon(io.element.android.libraries.designsystem.R.drawable.ic_notification)
            .setContentTitle(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(openIntent(null, 2))
            .addAction(0, context.getString(R.string.gsec_lora_device_disconnect), disconnect)
            .build()
    }

    fun showMessage(event: LoRaEngineEvent.Incoming) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        ensureChannels()
        val title = if (event.sender != null) {
            context.getString(R.string.gsec_lora_notification_group_title, event.title, event.sender)
        } else {
            context.getString(R.string.gsec_lora_notification_title, event.title)
        }
        val notification = NotificationCompat.Builder(context, MESSAGES_CHANNEL_ID)
            .setSmallIcon(io.element.android.libraries.designsystem.R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(event.text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(event.text))
            .setAutoCancel(true)
            .setContentIntent(openIntent(event.conversationId, event.conversationId.hashCode()))
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .build()
        @Suppress("MissingPermission")
        NotificationManagerCompat.from(context).notify(MESSAGE_TAG, event.conversationId.hashCode(), notification)
    }

    fun cancel(conversationId: String) {
        NotificationManagerCompat.from(context).cancel(MESSAGE_TAG, conversationId.hashCode())
    }

    companion object {
        const val SERVICE_CHANNEL_ID = "gsec_lora_service"
        const val MESSAGES_CHANNEL_ID = "gsec_lora_messages"
        const val SERVICE_NOTIFICATION_ID = 0x1041
        private const val MESSAGE_TAG = "gsec_lora"
    }
}
