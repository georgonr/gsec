/*
 * GSEC (LORA-CORE, LORA-PHASE2): the LoRa board of this phone — one board per phone (app scope) and the LoRa engine of
 * the account that last used it (remembered, so the foreground service, boot and the companion device service work
 * without the UI). Remembers the board (address + name in app-private SharedPreferences, no secrets) and reconnects:
 *  - while the connected-device service runs (spec §11.2): right away with connectGatt(autoConnect = true);
 *  - otherwise on session start, Bluetooth on and after a lost link (backoff 2 s → 30 s);
 *  - never after a cancelled PIN (REASON_NOT_PAIRED): the user chooses the device again.
 * Only with the Bluetooth permission already granted (it is asked only when the user searches for a device).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl

import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import io.element.android.features.lora.impl.ble.AndroidBleTransport
import io.element.android.features.lora.impl.ble.BluetoothProblem
import io.element.android.features.lora.impl.ble.DiscoveredRadio
import io.element.android.features.lora.impl.ble.LinkState
import io.element.android.features.lora.impl.db.SqlLoRaStore
import io.element.android.features.lora.impl.service.LoRaCompanion
import io.element.android.features.lora.impl.service.LoRaConnectionService
import io.element.android.features.lora.impl.service.LoRaNotifications
import io.element.android.libraries.cryptography.api.SecretKeyRepository
import io.element.android.libraries.di.annotations.AppCoroutineScope
import io.element.android.libraries.di.annotations.ApplicationContext
import io.element.android.libraries.gseccore.LoRaEngine
import io.element.android.libraries.gseccore.LoRaEngineEvent
import io.element.android.libraries.gseccore.LoRaEngineStatus
import io.element.android.libraries.gseccore.LoRaStore
import io.element.android.libraries.gseccore.GSecCoreClient
import io.element.android.libraries.sessionstorage.api.observer.SessionListener
import io.element.android.libraries.sessionstorage.api.observer.SessionObserver
import io.element.android.services.appnavstate.api.AppForegroundStateService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

enum class RadioPhase { NoDevice, Unsupported, PermissionMissing, BluetoothOff, PairingFailed, Disconnected, Connecting, Ready }

data class RadioState(
    val phase: RadioPhase = RadioPhase.NoDevice,
    val deviceName: String? = null,
    val engine: LoRaEngineStatus = LoRaEngineStatus(),
    val serviceRunning: Boolean = false,
) {
    val isReady: Boolean get() = phase == RadioPhase.Ready && engine.ready
}

@ContributesTo(AppScope::class)
interface LoRaBindings {
    fun loRaManager(): LoRaManager
}

@OptIn(ExperimentalCoroutinesApi::class)
@SingleIn(AppScope::class)
@Inject
class LoRaManager(
    @ApplicationContext private val context: Context,
    @AppCoroutineScope private val appScope: CoroutineScope,
    private val secretKeyRepository: SecretKeyRepository,
    private val appForegroundStateService: AppForegroundStateService,
    sessionObserver: SessionObserver,
) {
    private val prefs = LoRaStorage.prefs(context)
    val transport = AndroidBleTransport(context)
    val client = GSecCoreClient(write = transport::write, log = { Log.i(TAG, it) })
    val companion = LoRaCompanion(context)
    private val notifications = LoRaNotifications(context)

    private val wantConnect = MutableStateFlow(false)
    private val pairingFailed = MutableStateFlow(false)
    private val _address = MutableStateFlow(prefs.getString(KEY_ADDRESS, null))
    private val _name = MutableStateFlow(prefs.getString(KEY_NAME, null))
    private val _serviceRunning = MutableStateFlow(false)
    private val bluetoothTick = MutableStateFlow(0)
    private var started = false
    private var reconnectJob: Job? = null
    private var reconnectAttempts = 0

    /** The account whose LoRa data is in use (remembered for the service / boot). */
    private val _userId = MutableStateFlow(prefs.getString(KEY_USER, null))
    private val _engine = MutableStateFlow<LoRaEngine?>(null)
    val engine: StateFlow<LoRaEngine?> = _engine.asStateFlow()
    private val _store = MutableStateFlow<LoRaStore?>(null)
    val store: StateFlow<LoRaStore?> = _store.asStateFlow()

    val state: StateFlow<RadioState> = combine(
        transport.link,
        _engine.flatMapLatest { it?.status ?: flowOf(LoRaEngineStatus()) },
        combine(_address, _name, bluetoothTick, pairingFailed) { a, n, _, p -> Triple(a, n, p) },
        _serviceRunning,
    ) { link, status, (address, name, failed), service ->
        val problem = transport.bluetoothProblem()
        val phase = when {
            address == null -> RadioPhase.NoDevice
            problem == BluetoothProblem.Unsupported -> RadioPhase.Unsupported
            problem == BluetoothProblem.PermissionMissing -> RadioPhase.PermissionMissing
            problem == BluetoothProblem.Off -> RadioPhase.BluetoothOff
            link == LinkState.Ready && status.ready -> RadioPhase.Ready
            link == LinkState.Connecting || link == LinkState.Pairing || link == LinkState.Ready -> RadioPhase.Connecting
            failed -> RadioPhase.PairingFailed
            else -> RadioPhase.Disconnected
        }
        RadioState(phase = phase, deviceName = name, engine = status, serviceRunning = service)
    }.stateIn(appScope, SharingStarted.Eagerly, RadioState())

    val radios: StateFlow<List<DiscoveredRadio>> get() = transport.radios
    val scanning: StateFlow<Boolean> get() = transport.scanning

    // MARK: migration notice (Meshtastic era)

    private val oldDir get() = File(context.noBackupFilesDir, "gsec-lora")
    private val _migrationPending = MutableStateFlow(false)
    val migrationPending: StateFlow<Boolean> = _migrationPending.asStateFlow()

    init {
        transport.onFrame = client::onFrame
        transport.link.onEach(::onLinkChanged).launchIn(appScope)
        _engine.flatMapLatest { it?.events ?: emptyFlow() }.onEach(::onEngineEvent).launchIn(appScope)
        sessionObserver.addListener(object : SessionListener {
            override suspend fun onSessionDeleted(userId: String, wasLastSession: Boolean) {
                // LoRa messages, contacts and group secrets of an account go with the account (logout)
                if (_userId.value == userId) {
                    disconnect()
                    closeEngine()
                    _userId.value = null
                    prefs.edit { remove(KEY_USER) }
                }
                withContext(Dispatchers.IO) { SqlLoRaStore.delete(context, userId) }
                Log.i(TAG, "account LoRa data deleted (logout)")
            }
        })
        appScope.launch(Dispatchers.IO) {
            checkMigration()
            _userId.value?.let { openEngine(it) }
        }
    }

    private suspend fun checkMigration() {
        val stateFile = File(oldDir, "lora-state.json")
        if (!oldDir.exists()) return
        val hadRadio = runCatching { stateFile.exists() && stateFile.readText().contains("\"lastDeviceId\"") }.getOrDefault(false)
        if (hadRadio) _migrationPending.value = true else deleteOldData()
    }

    fun acknowledgeMigration() {
        _migrationPending.value = false
        appScope.launch(Dispatchers.IO) { deleteOldData() }
    }

    private suspend fun deleteOldData() {
        oldDir.deleteRecursively()
        runCatching { secretKeyRepository.deleteKey(OLD_KEY_ALIAS) }
        Log.i(TAG, "old Meshtastic LoRa data deleted")
    }

    // MARK: account / engine

    /** The session of [userId] is in use: its LoRa data is the one the board talks to. */
    suspend fun useAccount(userId: String) {
        if (_userId.value == userId && _engine.value != null) return
        withContext(Dispatchers.IO) {
            closeEngine()
            _userId.value = userId
            prefs.edit { putString(KEY_USER, userId) }
            openEngine(userId)
        }
        // a board already connected for another account: run the sequence again for this one
        if (transport.link.value == LinkState.Ready) appScope.launch { attachEngine() }
    }

    @Synchronized
    private fun openEngine(userId: String) {
        if (_engine.value != null) return
        val store = runCatching { SqlLoRaStore.open(context, userId) }.onFailure { Log.e(TAG, "store not opened", it) }.getOrNull() ?: return
        _store.value = store
        _engine.value = LoRaEngine(store = store, scope = appScope, log = { Log.i(TAG, it) })
        Log.i(TAG, "engine ready for the account")
    }

    @Synchronized
    private fun closeEngine() {
        _engine.value?.detach()
        _engine.value = null
        (_store.value as? SqlLoRaStore)?.close()
        _store.value = null
    }

    // MARK: lifecycle

    /** Session start / service start: watch Bluetooth and reconnect to the remembered board. */
    @Synchronized
    fun ensureStarted() {
        if (started) return
        started = true
        ContextCompat.registerReceiver(
            context,
            object : BroadcastReceiver() {
                override fun onReceive(c: Context, intent: Intent) {
                    val s = intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)
                    if (s == BluetoothAdapter.STATE_ON) {
                        Log.i(TAG, "bluetooth on: reconnecting")
                        reconnectAttempts = 0
                        reconnectIfRemembered()
                    }
                    bluetoothTick.update { it + 1 }
                }
            },
            IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED),
            ContextCompat.RECEIVER_EXPORTED,
        )
        reconnectIfRemembered()
        appScope.launch {
            while (true) {
                delay(BATTERY_INTERVAL_MS)
                if (state.value.isReady) _engine.value?.refreshBattery()
            }
        }
        // timers of the send queue are wall-clock (due_ms): re-check on every return to the foreground
        appForegroundStateService.isInForeground.onEach { if (it) _engine.value?.kick() }.launchIn(appScope)
    }

    /** Only with the permission already granted: never asks for anything by itself. */
    fun reconnectIfRemembered() {
        val address = _address.value ?: return
        if (!transport.hasConnectPermission() || pairingFailed.value) return
        wantConnect.value = true
        transport.connect(address, autoConnect = _serviceRunning.value)
    }

    fun connect(radio: DiscoveredRadio) = connect(radio.address, radio.displayName)

    fun connect(address: String, name: String) {
        transport.stopScan()
        if (_address.value != address) transport.disconnect()
        prefs.edit {
            putString(KEY_ADDRESS, address)
            putString(KEY_NAME, name)
        }
        _address.value = address
        _name.value = name
        reconnectAttempts = 0
        pairingFailed.value = false
        wantConnect.value = true
        Log.i(TAG, "connect: user chose a device")
        transport.connect(address, userInitiated = true)
    }

    /** "Disconnect": stays disconnected until the next app start / Bluetooth on / user action; the service stops. */
    fun disconnect() {
        wantConnect.value = false
        reconnectJob?.cancel()
        transport.disconnect()
        stopService()
    }

    /** "Forget device": also ends the companion association. The system bond stays (Android settings). */
    fun forget() {
        disconnect()
        companion.disassociate(_address.value)
        prefs.edit {
            remove(KEY_ADDRESS)
            remove(KEY_NAME)
        }
        _address.value = null
        _name.value = null
    }

    fun startScan() = transport.startScan()

    fun stopScan() = transport.stopScan()

    fun bluetoothProblem(): BluetoothProblem? = transport.bluetoothProblem()

    // MARK: service

    /** Called by [LoRaConnectionService] when it runs in the foreground / stops. */
    fun onServiceRunning(running: Boolean) {
        _serviceRunning.value = running
    }

    private fun startService() {
        if (_serviceRunning.value || _address.value == null) return
        if (!transport.hasConnectPermission()) return
        runCatching { LoRaConnectionService.start(context) }.onFailure { Log.w(TAG, "service not started: ${it.javaClass.simpleName}") }
    }

    private fun stopService() {
        if (_serviceRunning.value) LoRaConnectionService.stop(context)
    }

    // MARK: link

    private fun onLinkChanged(link: LinkState) {
        when (link) {
            LinkState.Ready -> {
                reconnectAttempts = 0
                pairingFailed.value = false
                appScope.launch { attachEngine() }
            }
            is LinkState.Disconnected -> {
                _engine.value?.detach()
                client.reset()
                if (link.reason == AndroidBleTransport.REASON_NOT_PAIRED) {
                    wantConnect.value = false
                    pairingFailed.value = true
                    reconnectJob?.cancel()
                    Log.i(TAG, "not paired: automatic reconnect stopped")
                } else if (wantConnect.value && link.reason != "disconnected by app") {
                    scheduleReconnect()
                }
            }
            LinkState.Connecting, LinkState.Pairing -> Unit
        }
    }

    private suspend fun attachEngine() {
        val engine = _engine.value ?: run {
            Log.w(TAG, "connected but no account uses LoRa yet")
            return
        }
        val ok = engine.attach(client)
        if (!ok) {
            Log.w(TAG, "connect: no SELF_INFO, dropping the link")
            transport.disconnect()
            if (wantConnect.value) scheduleReconnect()
            return
        }
        Log.i(TAG, "connected: ready")
        // spec §11.2: the service starts with the first successful connection from the foreground
        startService()
    }

    private fun scheduleReconnect() {
        val address = _address.value ?: return
        reconnectJob?.cancel()
        if (_serviceRunning.value) {
            // the service keeps the link: the stack reconnects when the board is back (no timeout)
            Log.i(TAG, "reconnect: auto connect while the service runs")
            transport.connect(address, autoConnect = true)
            return
        }
        val delayMs = minOf(MAX_BACKOFF_MS, MIN_BACKOFF_MS * (1L shl minOf(reconnectAttempts, 4)))
        reconnectAttempts++
        Log.i(TAG, "reconnect in ${delayMs / 1000} s")
        reconnectJob = appScope.launch {
            delay(delayMs)
            if (wantConnect.value && transport.link.value is LinkState.Disconnected && transport.bluetoothProblem() == null) {
                transport.connect(address)
            }
        }
    }

    // MARK: notifications

    private fun onEngineEvent(event: LoRaEngineEvent) {
        when (event) {
            is LoRaEngineEvent.Incoming -> {
                val openHere = appForegroundStateService.isInForeground.value && _engine.value?.openConversationId == event.conversationId
                if (!openHere) notifications.showMessage(event)
            }
        }
    }

    fun cancelNotifications(conversationId: String) = notifications.cancel(conversationId)

    companion object {
        const val TAG = AndroidBleTransport.TAG
        private const val KEY_ADDRESS = "address"
        private const val KEY_NAME = "name"
        private const val KEY_USER = "user"
        private const val OLD_KEY_ALIAS = "gsec_lora_x25519_wrap"
        private const val MIN_BACKOFF_MS = 2_000L
        private const val MAX_BACKOFF_MS = 30_000L
        private const val BATTERY_INTERVAL_MS = 5 * 60_000L
    }
}
