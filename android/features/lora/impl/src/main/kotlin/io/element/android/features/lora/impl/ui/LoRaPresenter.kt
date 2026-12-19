/*
 * GSEC (LORA-PHASE2): state of the LoRa tab (spec §12) from the radio manager and this account's LoRa database
 * (LoRaEngine / LoRaStore). The database is read off the main thread on every change (store.changes), the texts are
 * built by LoRaMapper. Actions go to the engine (sending, contacts, groups) or the manager (device).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.core.os.ConfigurationCompat
import dev.zacsweers.metro.Inject
import io.element.android.features.lora.impl.LoRaManager
import io.element.android.features.lora.impl.LoRaSession
import io.element.android.features.lora.impl.R
import io.element.android.features.lora.impl.RadioPhase
import io.element.android.libraries.architecture.Presenter
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.gseccore.AddContactResult
import io.element.android.libraries.gseccore.AdvertResult
import io.element.android.libraries.gseccore.GroupResult
import io.element.android.libraries.gseccore.GroupRow
import io.element.android.libraries.gseccore.LoRaGroupKind
import io.element.android.libraries.gseccore.LoRaQr
import io.element.android.libraries.gseccore.LoRaQrPayload
import io.element.android.libraries.gseccore.LoRaStore
import io.element.android.libraries.gseccore.MessageRow
import io.element.android.libraries.gseccore.MetaKeys
import io.element.android.libraries.gseccore.PathResult
import io.element.android.libraries.gseccore.GsecChannels
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.DecimalFormatSymbols
import java.util.Locale

sealed interface LoRaEvent {
    data object StartScan : LoRaEvent
    data object StopScan : LoRaEvent
    data class Connect(val address: String, val name: String) : LoRaEvent
    data object Reconnect : LoRaEvent
    data object Disconnect : LoRaEvent
    data object Forget : LoRaEvent
    data class SetNodeName(val name: String) : LoRaEvent
    data class OpenConversation(val id: String) : LoRaEvent
    data class CloseConversation(val id: String) : LoRaEvent
    data class OpenContact(val publicKey: String) : LoRaEvent
    data class Send(val conversationId: String, val text: String) : LoRaEvent
    data class Retry(val messageId: String) : LoRaEvent
    data class DeleteMessage(val messageId: String) : LoRaEvent
    data class AddContact(val publicKeyHex: String, val name: String) : LoRaEvent
    data class AddHeard(val publicKeyHex: String) : LoRaEvent
    data class RemoveContact(val publicKeyHex: String) : LoRaEvent
    data class RenameContact(val publicKeyHex: String, val alias: String) : LoRaEvent
    data class FindRoute(val publicKeyHex: String) : LoRaEvent
    data object ClearRouteMessage : LoRaEvent
    data object Cleanup : LoRaEvent
    data class CreatePrivateGroup(val name: String) : LoRaEvent
    data class RemoveGroup(val secretHex: String) : LoRaEvent
    data class Scanned(val text: String) : LoRaEvent
    data object LoadGsecRooms : LoRaEvent
    data class PickGsecRoom(val room: LoRaGsecRoomState) : LoRaEvent
    data object Announce : LoRaEvent
    data class OpenRoom(val roomId: String) : LoRaEvent
    data class ShowInfo(val text: String) : LoRaEvent
    data object DismissInfo : LoRaEvent
    data object ConsumeAfter : LoRaEvent
}

/** Where to go after an asynchronous add finished (e.g. a scanned QR code was a group). */
enum class LoRaAfter { Contacts, Groups, Network }

@Immutable
data class LoRaState(
    val home: LoRaHomeState,
    val device: LoRaDeviceState,
    val add: LoRaAddState,
    val outOfRange: LoRaOutOfRangeState,
    val olderNetwork: List<LoRaNetworkRowState>,
    val savedPeople: List<LoRaContactRowState>,
    val foundDevices: List<LoRaFoundDevice>,
    /** null while loading. */
    val gsecRooms: List<LoRaGsecRoomState>?,
    /** The open conversation (OpenConversation). */
    val conversation: LoRaConversationScreenState?,
    val profile: (String) -> LoRaProfileState?,
    val contactLink: (String) -> String?,
    val contactAlias: (String) -> String?,
    val groupLink: (String) -> String?,
    val gsecRoomOf: (String) -> String?,
    val routeMessage: String?,
    val isFindingRoute: Boolean,
    val info: String?,
    val after: LoRaAfter?,
    val canUseCompanion: Boolean,
    val texts: LoRaMapper,
    val eventSink: (LoRaEvent) -> Unit,
)

@Inject
class LoRaPresenter(
    private val manager: LoRaManager,
    private val session: LoRaSession,
    private val matrixClient: MatrixClient,
) : Presenter<LoRaState> {
    @Composable
    override fun present(): LoRaState {
        val radio by manager.state.collectAsState()
        val radios by manager.radios.collectAsState()
        val store by manager.store.collectAsState()
        val engine by manager.engine.collectAsState()
        val noChanges = remember { MutableStateFlow(0L) }
        val changes by (store?.changes ?: noChanges).collectAsState()
        val scope = rememberCoroutineScope()
        var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
        var data by remember { mutableStateOf(LoRaData()) }
        var allGroups by remember { mutableStateOf(emptyList<GroupRow>()) }
        var openId by remember { mutableStateOf<String?>(null) }
        var messages by remember { mutableStateOf(emptyList<MessageRow>()) }
        var info by remember { mutableStateOf<String?>(null) }
        var after by remember { mutableStateOf<LoRaAfter?>(null) }
        var routeMessage by remember { mutableStateOf<String?>(null) }
        var isFindingRoute by remember { mutableStateOf(false) }
        var gsecRooms by remember { mutableStateOf<List<LoRaGsecRoomState>?>(null) }
        var roomNames by remember { mutableStateOf(emptyMap<String, String>()) }

        val resources = LocalContext.current.resources
        val locale = ConfigurationCompat.getLocales(LocalConfiguration.current).get(0) ?: Locale.getDefault()
        val text = remember(resources, locale) {
            LoRaText(ResourceLoRaStrings(resources, DecimalFormatSymbols.getInstance(locale).decimalSeparator))
        }
        val mapper = remember(text) { LoRaMapper(text) }
        val strings = text.strings

        // Relative times („pred 3 min“) move on.
        LaunchedEffect(Unit) {
            while (true) {
                delay(30_000)
                nowMs = System.currentTimeMillis()
            }
        }
        LaunchedEffect(store, engine, changes, radio.engine.boardKey, roomNames) {
            val s = store ?: run {
                data = LoRaData()
                return@LaunchedEffect
            }
            val e = engine
            val boardKey = radio.engine.boardKey
            val (loaded, groups) = withContext(Dispatchers.IO) { load(s, e?.visibleGroups(), boardKey, roomNames) }
            data = loaded
            allGroups = groups
            nowMs = System.currentTimeMillis()
        }
        LaunchedEffect(store, changes, openId) {
            val s = store
            val id = openId
            messages = if (s == null || id == null) emptyList() else withContext(Dispatchers.IO) { s.messages(id) }
            val e = engine
            if (id != null && e != null) withContext(Dispatchers.IO) { e.markRead(id) }
        }
        // Names of gsec rooms of migrated read-only conversations.
        LaunchedEffect(data.conversations) {
            val missing = data.conversations.map { it.id }.filter { it.startsWith("p:room:") }.map { it.removePrefix("p:room:") }
                .filter { it.isNotEmpty() && it !in roomNames }
            if (missing.isEmpty()) return@LaunchedEffect
            val found = missing.associateWith { id ->
                runCatching { matrixClient.getRoomInfo(RoomId(id)).getOrNull()?.name }.getOrNull().orEmpty()
            }.filterValues { it.isNotEmpty() }
            if (found.isNotEmpty()) roomNames = roomNames + found
        }

        fun groupResult(result: GroupResult) {
            when (result) {
                is GroupResult.Added -> after = LoRaAfter.Groups
                is GroupResult.NoFreeSlot -> info = strings.get(R.string.gsec_lora_group_no_slot, result.maxChannels)
                GroupResult.NotConnected -> info = strings.get(R.string.gsec_lora_connect_first)
                GroupResult.Invalid -> Unit
                GroupResult.PublicNotAllowed -> info = strings.get(R.string.gsec_lora_group_public_rejected)
            }
        }

        fun handle(event: LoRaEvent) {
            val e = engine
            when (event) {
                LoRaEvent.StartScan -> manager.startScan()
                LoRaEvent.StopScan -> manager.stopScan()
                is LoRaEvent.Connect -> manager.connect(event.address, event.name)
                LoRaEvent.Reconnect -> manager.reconnectIfRemembered()
                LoRaEvent.Disconnect -> manager.disconnect()
                LoRaEvent.Forget -> manager.forget()
                is LoRaEvent.SetNodeName -> scope.launch {
                    if (e?.setNodeName(event.name) != true) info = strings.get(R.string.gsec_lora_connect_first)
                }
                is LoRaEvent.OpenConversation -> {
                    openId = event.id
                    e?.openConversationId = event.id
                    manager.cancelNotifications(event.id)
                }
                is LoRaEvent.CloseConversation -> {
                    if (openId == event.id) openId = null
                    if (e != null) {
                        if (e.openConversationId == event.id) e.openConversationId = null
                        scope.launch(Dispatchers.IO) { e.markRead(event.id) }
                    }
                }
                is LoRaEvent.OpenContact -> scope.launch { e?.openContactConversation(event.publicKey) }
                is LoRaEvent.Send -> scope.launch {
                    if (e == null) info = strings.get(R.string.gsec_lora_connect_first) else e.sendText(event.conversationId, event.text)
                }
                is LoRaEvent.Retry -> scope.launch { e?.retry(event.messageId) }
                is LoRaEvent.DeleteMessage -> scope.launch(Dispatchers.IO) { store?.deleteMessage(event.messageId) }
                is LoRaEvent.AddContact -> scope.launch {
                    when (e?.addContact(event.publicKeyHex.lowercase(), event.name.trim())) {
                        AddContactResult.Invalid -> info = strings.get(R.string.gsec_lora_invalid_public_key)
                        AddContactResult.IsInfrastructure -> info = strings.get(R.string.gsec_lora_qr_infrastructure)
                        null -> info = strings.get(R.string.gsec_lora_contact_failed)
                        else -> Unit
                    }
                }
                is LoRaEvent.AddHeard -> scope.launch { e?.saveHeard(event.publicKeyHex) }
                is LoRaEvent.RemoveContact -> scope.launch { e?.removeContact(event.publicKeyHex) }
                is LoRaEvent.RenameContact -> scope.launch(Dispatchers.IO) { e?.rename(event.publicKeyHex, event.alias) }
                is LoRaEvent.FindRoute -> {
                    isFindingRoute = true
                    routeMessage = null
                    scope.launch {
                        val result = e?.rediscoverPath(event.publicKeyHex) ?: PathResult.NotConnected
                        isFindingRoute = false
                        routeMessage = when (result) {
                            is PathResult.Found -> strings.get(R.string.gsec_lora_profile_route_found, text.route(result.route))
                            PathResult.NotFound -> strings.get(R.string.gsec_lora_profile_route_not_found)
                            PathResult.NotConnected -> strings.get(R.string.gsec_lora_connect_first)
                        }
                    }
                }
                LoRaEvent.ClearRouteMessage -> routeMessage = null
                LoRaEvent.Cleanup -> scope.launch { e?.cleanup() }
                is LoRaEvent.CreatePrivateGroup -> scope.launch {
                    groupResult(e?.addGroup(event.name.trim(), LoRaGroupKind.Private) ?: GroupResult.NotConnected)
                }
                is LoRaEvent.RemoveGroup -> scope.launch { e?.removeGroup(event.secretHex) }
                is LoRaEvent.Scanned -> scope.launch {
                    when (val qr = LoRaQr.parse(event.text)) {
                        null -> info = strings.get(R.string.gsec_lora_qr_invalid)
                        is LoRaQrPayload.Contact -> when (e?.addContact(qr.publicKeyHex, qr.name, qr.type)) {
                            AddContactResult.IsInfrastructure -> {
                                info = strings.get(R.string.gsec_lora_qr_infrastructure)
                                after = LoRaAfter.Network
                            }
                            AddContactResult.Invalid, null -> info = strings.get(R.string.gsec_lora_contact_failed)
                            else -> after = LoRaAfter.Contacts
                        }
                        is LoRaQrPayload.Group -> {
                            val secret = qr.secretHex.lowercase()
                            // D178: a Public / #hashtag QR or link is refused, connected or not
                            if (GsecChannels.isPublic(qr.name, secret)) {
                                groupResult(GroupResult.PublicNotAllowed)
                            } else {
                                groupResult(e?.addGroup(qr.name, LoRaGroupKind.Private, secret) ?: GroupResult.NotConnected)
                            }
                        }
                        is LoRaQrPayload.SignedAdvert -> if (e?.importAdvert(qr.raw) == true) {
                            after = LoRaAfter.Contacts
                        } else {
                            info = strings.get(R.string.gsec_lora_contact_failed)
                        }
                    }
                }
                LoRaEvent.LoadGsecRooms -> scope.launch {
                    gsecRooms = null
                    gsecRooms = session.eligibleDms().map { LoRaGsecRoomState(it.roomId, it.name) }
                }
                is LoRaEvent.PickGsecRoom -> scope.launch {
                    session.exchangeKeysIn(event.room.id)
                    info = strings.get(R.string.gsec_lora_add_gsec_pending, event.room.name)
                    after = LoRaAfter.Contacts
                }
                LoRaEvent.Announce -> scope.launch {
                    info = when (e?.advertManually() ?: AdvertResult.NotConnected) {
                        AdvertResult.Sent -> strings.get(R.string.gsec_lora_add_announce_done)
                        AdvertResult.TooSoon -> strings.get(R.string.gsec_lora_add_announce_too_soon)
                        AdvertResult.NotConnected, AdvertResult.Failed -> strings.get(R.string.gsec_lora_connect_first)
                    }
                }
                is LoRaEvent.OpenRoom -> session.openRoom(event.roomId)
                is LoRaEvent.ShowInfo -> info = event.text
                LoRaEvent.DismissInfo -> info = null
                LoRaEvent.ConsumeAfter -> after = null
            }
        }

        val current = data
        val conversation = openId?.let { mapper.conversation(it, messages, radio, current, allGroups, nowMs) }
        val canUseCompanion = remember(radio.phase) { radio.phase != RadioPhase.Unsupported && manager.companion.isAvailable() }
        return LoRaState(
            home = mapper.home(radio, current, nowMs),
            device = mapper.device(radio, current, nowMs),
            add = mapper.add(radio, current, nowMs),
            outOfRange = mapper.outOfRange(current, nowMs),
            olderNetwork = mapper.olderNetwork(current, nowMs),
            savedPeople = mapper.savedPeople(current, nowMs),
            foundDevices = radios.map { LoRaFoundDevice(it.address, it.displayName, it.rssi) },
            gsecRooms = gsecRooms,
            conversation = conversation,
            profile = { key -> current.contacts.firstOrNull { it.publicKey == key }?.let { mapper.profile(it, nowMs) } },
            contactLink = { key ->
                current.contacts.firstOrNull { it.publicKey == key }?.let { LoRaQr.contact(it.name.ifEmpty { it.displayName }, key, it.type) }
            },
            contactAlias = { key -> current.contacts.firstOrNull { it.publicKey == key }?.displayName },
            groupLink = { secret ->
                allGroups.firstOrNull { it.secretHex == secret && !it.isPublic }?.let { LoRaQr.group(it.name, it.secretHex) }
            },
            gsecRoomOf = { key -> current.contacts.firstOrNull { it.publicKey == key }?.gsecRoomId },
            routeMessage = routeMessage,
            isFindingRoute = isFindingRoute,
            info = info,
            after = after,
            canUseCompanion = canUseCompanion,
            texts = mapper,
            eventSink = ::handle,
        )
    }

    private fun load(
        store: LoRaStore,
        visibleGroups: List<GroupRow>?,
        boardKey: String?,
        roomNames: Map<String, String>,
    ): Pair<LoRaData, List<GroupRow>> {
        val conversations = store.conversations()
        val lastMessages = conversations.mapNotNull { c -> store.messages(c.id).lastOrNull()?.let { c.id to it } }.toMap()
        val key = boardKey ?: store.meta(MetaKeys.LAST_BOARD_KEY)
        val all = store.groups()
        val data = LoRaData(
            contacts = store.contacts(),
            conversations = conversations,
            lastMessages = lastMessages,
            groups = visibleGroups ?: all.filterNot { it.isPublic },
            boardKey = key,
            boardContactKeys = key?.let { store.boardContacts(it).map { c -> c.publicKey }.toSet() }.orEmpty(),
            usedGroupSlots = key?.let { store.boardSlots(it).size } ?: 0,
            roomNames = roomNames,
        )
        return data to all
    }
}
