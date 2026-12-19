/*
 * GSEC (LORA-PHASE2): the system tells gsec that the associated LoRa board is in range (presence observation, spec
 * §11.2) — then the connected-device service starts, which is allowed from the background with
 * REQUEST_COMPANION_START_FOREGROUND_SERVICES_FROM_BACKGROUND and a CDM association.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.service

import android.companion.AssociationInfo
import android.companion.CompanionDeviceService
import android.companion.DevicePresenceEvent
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import io.element.android.features.lora.impl.LoRaManager

@RequiresApi(Build.VERSION_CODES.S)
class LoRaCompanionService : CompanionDeviceService() {
    private fun appeared() {
        Log.i(LoRaManager.TAG, "companion: board in range, starting the LoRa service")
        runCatching { LoRaConnectionService.start(applicationContext) }
            .onFailure { Log.w(LoRaManager.TAG, "companion: service not started: ${it.javaClass.simpleName}") }
    }

    @Deprecated("API 31-32")
    override fun onDeviceAppeared(address: String) = appeared()

    @Deprecated("API 33-35")
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    override fun onDeviceAppeared(associationInfo: AssociationInfo) = appeared()

    @RequiresApi(36)
    override fun onDevicePresenceEvent(event: DevicePresenceEvent) {
        if (event.event == DevicePresenceEvent.EVENT_BLE_APPEARED || event.event == DevicePresenceEvent.EVENT_BT_CONNECTED) appeared()
    }
}
