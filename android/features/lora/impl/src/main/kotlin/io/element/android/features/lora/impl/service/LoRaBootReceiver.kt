/*
 * GSEC (LORA-PHASE2): after boot the connected-device service starts again when a board is remembered (spec §11.2;
 * BOOT_COMPLETED may start a connectedDevice service, Android 15 blocks only other types).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import io.element.android.features.lora.impl.LoRaManager

class LoRaBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val prefs = io.element.android.features.lora.impl.LoRaStorage.prefs(context)
        if (prefs.getString("address", null) == null) return
        Log.i(LoRaManager.TAG, "boot: starting the LoRa service")
        runCatching { LoRaConnectionService.start(context.applicationContext) }
            .onFailure { Log.w(LoRaManager.TAG, "boot: service not started: ${it.javaClass.simpleName}") }
    }
}
