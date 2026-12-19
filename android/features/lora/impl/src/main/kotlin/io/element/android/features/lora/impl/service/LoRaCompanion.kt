/*
 * GSEC (LORA-PHASE2): Companion Device Manager (spec §11.2). On API ≥ 33 with location services on, "Find
 * device" uses the system device picker (filter: Nordic UART service 6E400001…, one device), then the PIN bond and
 * GATT as before. The association lets the connected-device service start from the background and lets the system
 * tell gsec when the board is in range (presence observation). Otherwise the in-app scan stays (without starting
 * from the background). "Forget device" ends the association.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.service

import android.annotation.SuppressLint
import android.bluetooth.le.ScanFilter
import android.companion.AssociationInfo
import android.companion.AssociationRequest
import android.companion.BluetoothLeDeviceFilter
import android.companion.CompanionDeviceManager
import android.companion.ObservingDevicePresenceRequest
import android.content.Context
import android.content.IntentSender
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.ParcelUuid
import android.util.Log
import androidx.annotation.RequiresApi
import io.element.android.features.lora.impl.LoRaManager
import io.element.android.libraries.gseccore.GSecCoreBle
import java.util.UUID
import java.util.concurrent.Executor
import java.util.regex.Pattern

class LoRaCompanion(private val context: Context) {
    private val cdm: CompanionDeviceManager?
        get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) context.getSystemService(CompanionDeviceManager::class.java) else null

    /** The system picker can be used: API ≥ 33, the feature exists and location services are on. */
    fun isAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || cdm == null) return false
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_COMPANION_DEVICE_SETUP)) return false
        val lm = context.getSystemService(LocationManager::class.java) ?: return false
        return lm.isLocationEnabled
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    fun associate(onPending: (IntentSender) -> Unit, onCreated: (address: String, name: String) -> Unit, onFailure: (String?) -> Unit) {
        val manager = cdm ?: return onFailure(null)
        val filter = BluetoothLeDeviceFilter.Builder()
            .setScanFilter(ScanFilter.Builder().setServiceUuid(ParcelUuid(UUID.fromString(GSecCoreBle.SERVICE))).build())
            .setNamePattern(Pattern.compile("^" + Pattern.quote(GSecCoreBle.NAME_PREFIX) + ".*"))
            .build()
        val request = AssociationRequest.Builder().addDeviceFilter(filter).setSingleDevice(true).build()
        val executor = Executor { it.run() }
        manager.associate(
            request,
            executor,
            object : CompanionDeviceManager.Callback() {
                override fun onAssociationPending(intentSender: IntentSender) = onPending(intentSender)

                override fun onAssociationCreated(associationInfo: AssociationInfo) {
                    val address = associationInfo.deviceMacAddress?.toString()?.uppercase() ?: return onFailure(null)
                    val name = associationInfo.displayName?.toString()?.removePrefix(GSecCoreBle.NAME_PREFIX) ?: "LoRa"
                    Log.i(TAG, "companion: associated")
                    observe(associationInfo)
                    onCreated(address, name)
                }

                override fun onFailure(error: CharSequence?) = onFailure(error?.toString())
            },
        )
    }

    @SuppressLint("MissingPermission")
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun observe(info: AssociationInfo) {
        val manager = cdm ?: return
        runCatching {
            if (Build.VERSION.SDK_INT >= 36) {
                manager.startObservingDevicePresence(ObservingDevicePresenceRequest.Builder().setAssociationId(info.id).build())
            } else {
                @Suppress("DEPRECATION")
                manager.startObservingDevicePresence(info.deviceMacAddress.toString())
            }
        }.onFailure { Log.w(TAG, "companion: presence not observed: ${it.javaClass.simpleName}") }
    }

    fun disassociate(address: String?) {
        if (address == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val manager = cdm ?: return
        runCatching {
            manager.myAssociations.filter { it.deviceMacAddress?.toString().equals(address, ignoreCase = true) }.forEach {
                manager.disassociate(it.id)
            }
        }.onFailure { Log.w(TAG, "companion: not disassociated: ${it.javaClass.simpleName}") }
    }

    companion object {
        private const val TAG = LoRaManager.TAG
    }
}
