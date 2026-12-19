/*
 * GSEC (LORA-PHASE2): the connected-device foreground service (spec §11.2). It keeps gsec out of App Standby while a
 * LoRa board is in use, so the link and the message drain go on with the phone locked. Started after the first
 * successful connection from the foreground, after boot and when the companion device service sees the board; stopped
 * by "Disconnect" (notification or device screen), "Forget device" and logout.
 * startForeground needs BLUETOOTH_CONNECT granted (Android 14+), checked before.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.service

import android.Manifest
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.element.android.features.lora.impl.LoRaBindings
import io.element.android.features.lora.impl.LoRaManager
import io.element.android.features.lora.impl.RadioPhase
import io.element.android.libraries.architecture.bindings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach

class LoRaConnectionService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var manager: LoRaManager
    private lateinit var notifications: LoRaNotifications
    private var foreground = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        manager = applicationContext.bindings<LoRaBindings>().loRaManager()
        notifications = LoRaNotifications(applicationContext)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_DISCONNECT) {
            Log.i(TAG, "service: disconnect from the notification")
            manager.disconnect()
            stopSelfNow()
            return START_NOT_STICKY
        }
        if (!canRun(applicationContext)) {
            Log.w(TAG, "service: Bluetooth permission missing, not started")
            stopSelfNow()
            return START_NOT_STICKY
        }
        if (!foreground) {
            val s = manager.state.value
            ServiceCompat.startForeground(
                this,
                LoRaNotifications.SERVICE_NOTIFICATION_ID,
                notifications.serviceNotification(s.deviceName, s.phase == RadioPhase.Ready),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE else 0,
            )
            foreground = true
            manager.onServiceRunning(true)
            manager.state.map { it.deviceName to (it.phase == RadioPhase.Ready) }.distinctUntilChanged()
                .onEach { (name, ready) ->
                    val nm = getSystemService(android.app.NotificationManager::class.java)
                    nm?.notify(LoRaNotifications.SERVICE_NOTIFICATION_ID, notifications.serviceNotification(name, ready))
                }
                .launchIn(scope)
            Log.i(TAG, "service: running")
        }
        manager.ensureStarted()
        manager.reconnectIfRemembered()
        return START_STICKY
    }

    private fun stopSelfNow() {
        if (foreground) ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        foreground = false
        stopSelf()
    }

    override fun onDestroy() {
        manager.onServiceRunning(false)
        scope.cancel()
        Log.i(TAG, "service: stopped")
        super.onDestroy()
    }

    companion object {
        const val ACTION_DISCONNECT = "io.element.android.features.lora.DISCONNECT"
        private const val TAG = LoRaManager.TAG

        /** API 31+: BLUETOOTH_CONNECT must be granted before startForeground (connectedDevice type). */
        fun canRun(context: Context): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

        fun start(context: Context) {
            if (!canRun(context)) return
            ContextCompat.startForegroundService(context, Intent(context, LoRaConnectionService::class.java))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, LoRaConnectionService::class.java))
        }
    }
}
