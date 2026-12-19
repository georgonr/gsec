/*
 * GSEC (LORA-PHASE2): database snapshot + radio state → the view state of the LoRa screens (spec §4, §12). Pure (the
 * clock is a parameter); the iPhone does the same in GSecCoreUI/LoRaSessionState.swift.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import io.element.android.features.lora.impl.R
import io.element.android.features.lora.impl.RadioPhase
import io.element.android.features.lora.impl.RadioState
import io.element.android.libraries.gseccore.Battery
import io.element.android.libraries.gseccore.ContactRow
import io.element.android.libraries.gseccore.ConversationId
import io.element.android.libraries.gseccore.ConversationRow
import io.element.android.libraries.gseccore.GroupRow
import io.element.android.libraries.gseccore.LoRaGroupKind
import io.element.android.libraries.gseccore.LoRaMessageState
import io.element.android.libraries.gseccore.LoRaNodeType
import io.element.android.libraries.gseccore.LoRaQr
import io.element.android.libraries.gseccore.LoRaRoute
import io.element.android.libraries.gseccore.LoRaTextLimit
import io.element.android.libraries.gseccore.LoRaTime
import io.element.android.libraries.gseccore.MessageRow
import io.element.android.libraries.gseccore.RadioParams
import java.util.Locale

/** What the LoRa screens read from the database (loaded off the main thread). */
data class LoRaData(
    val contacts: List<ContactRow> = emptyList(),
    val conversations: List<ConversationRow> = emptyList(),
    val lastMessages: Map<String, MessageRow> = emptyMap(),
    /** Groups shown in „Skupiny“ (removed ones are hidden). */
    val groups: List<GroupRow> = emptyList(),
    /** The connected (or last) board. */
    val boardKey: String? = null,
    val boardContactKeys: Set<String> = emptySet(),
    val usedGroupSlots: Int = 0,
    /** Names of gsec rooms of migrated read-only conversations (`p:room:<id>`). */
    val roomNames: Map<String, String> = emptyMap(),
)

class LoRaMapper(private val text: LoRaText) {
    private val s get() = text.strings

    // region device

    fun devicePhase(radio: RadioState): LoRaDevicePhase = when (radio.phase) {
        RadioPhase.NoDevice -> LoRaDevicePhase.NoDevice
        RadioPhase.Ready -> if (radio.isReady) LoRaDevicePhase.Connected else LoRaDevicePhase.Connecting
        RadioPhase.Connecting -> LoRaDevicePhase.Connecting
        RadioPhase.BluetoothOff -> LoRaDevicePhase.BluetoothOff
        RadioPhase.PairingFailed -> LoRaDevicePhase.PairingFailed
        RadioPhase.Disconnected, RadioPhase.Unsupported, RadioPhase.PermissionMissing -> LoRaDevicePhase.Disconnected
    }

    private fun deviceName(radio: RadioState): String =
        radio.deviceName ?: radio.engine.selfInfo?.name ?: s.get(R.string.gsec_lora_device)

    fun chip(radio: RadioState): LoRaChipState? =
        if (radio.phase == RadioPhase.NoDevice) null else LoRaChipState(deviceName(radio), devicePhase(radio))

    fun chipText(chip: LoRaChipState): String = when (chip.phase) {
        LoRaDevicePhase.Connected -> s.get(R.string.gsec_lora_chip_connected, chip.deviceName)
        LoRaDevicePhase.Connecting -> s.get(R.string.gsec_lora_chip_connecting, chip.deviceName)
        LoRaDevicePhase.Disconnected, LoRaDevicePhase.NoDevice -> s.get(R.string.gsec_lora_chip_disconnected, chip.deviceName)
        LoRaDevicePhase.BluetoothOff -> s.get(R.string.gsec_lora_chip_bt_off)
        LoRaDevicePhase.PairingFailed -> s.get(R.string.gsec_lora_chip_pairing_failed)
    }

    fun deviceStatusText(phase: LoRaDevicePhase): String = when (phase) {
        LoRaDevicePhase.Connected -> s.get(R.string.gsec_lora_device_connected_bt)
        LoRaDevicePhase.Connecting -> s.get(R.string.gsec_lora_device_connecting)
        LoRaDevicePhase.Disconnected, LoRaDevicePhase.NoDevice -> s.get(R.string.gsec_lora_device_disconnected)
        LoRaDevicePhase.BluetoothOff -> s.get(R.string.gsec_lora_bt_off)
        LoRaDevicePhase.PairingFailed -> s.get(R.string.gsec_lora_device_pairing_failed)
    }

    fun device(radio: RadioState, data: LoRaData, nowMs: Long): LoRaDeviceState {
        val phase = devicePhase(radio)
        val notice = when (radio.phase) {
            RadioPhase.Unsupported -> s.get(R.string.gsec_lora_bt_unsupported)
            RadioPhase.PermissionMissing -> s.get(R.string.gsec_lora_bt_unauthorized)
            else -> null
        }
        val base = LoRaDeviceState(
            name = if (radio.phase == RadioPhase.NoDevice) null else deviceName(radio),
            phase = phase,
            background = radio.serviceRunning,
            notice = notice,
        )
        if (phase != LoRaDevicePhase.Connected) return base
        val status = radio.engine
        val mv = status.batteryMilliVolts
        val recentSnr = status.lastSnr?.takeIf { status.lastSnrAtMs?.let { nowMs - it <= 60_000 } == true }?.toDouble()
        val info = status.deviceInfo
        return base.copy(
            battery = mv?.let { Battery.percent(it)?.let { p -> "$p %" } ?: "$it mV" },
            voltage = mv?.let { String.format(Locale.ROOT, "%.2f V", it / 1000.0).replace('.', s.decimalSeparator) },
            reception = text.reception(recentSnr),
            myName = status.selfInfo?.name,
            radio = status.selfInfo?.radio?.let(::preset),
            firmware = info?.let {
                if (it.firmwareVersion.isNotBlank()) {
                    if (it.buildDate.isBlank()) it.firmwareVersion else "${it.firmwareVersion} (${it.buildDate})"
                } else {
                    "v${it.firmwareVerCode}"
                }
            },
            contactsCapacity = info?.takeIf { it.maxContacts > 0 }?.let {
                s.get(R.string.gsec_lora_device_contacts_capacity, data.boardContactKeys.size, it.maxContacts)
            },
            groupsCapacity = info?.takeIf { it.maxChannels > 0 }?.let {
                s.get(R.string.gsec_lora_device_groups_capacity, data.usedGroupSlots, it.maxChannels)
            },
        )
    }

    /** „869,618 MHz · BW 62,5 kHz · SF 7 · CR 5“. */
    fun preset(p: RadioParams): String {
        val sep = s.decimalSeparator
        val mhz = trim(String.format(Locale.ROOT, "%.3f", p.freqKhz / 1000.0)).replace('.', sep)
        val khz = trim(String.format(Locale.ROOT, "%.1f", p.bwHz / 1000.0)).replace('.', sep)
        return "$mhz MHz · BW $khz kHz · SF ${p.sf} · CR ${p.cr}"
    }

    private fun trim(n: String) = if (n.contains('.')) n.trimEnd('0').trimEnd('.') else n

    // endregion

    // region home

    private fun people(data: LoRaData) = data.contacts.filter { it.type == LoRaNodeType.Chat.value && it.isSaved }

    private fun network(data: LoRaData) = data.contacts.filter { it.type in LoRaNodeType.Repeater.value..LoRaNodeType.Sensor.value }
        .sortedByDescending { it.heardAtMs ?: 0 }

    fun home(radio: RadioState, data: LoRaData, nowMs: Long): LoRaHomeState {
        val people = people(data)
        val inRange = people.filter { !LoRaTime.isOutOfRange(it.heardAtMs, nowMs) }.sortedByDescending { it.heardAtMs ?: 0 }
        val network = network(data)
        val lastHour = network.filter { (it.heardAtMs ?: 0) > nowMs - LoRaText.HOUR_MS }
        val lastDay = network.filter { (it.heardAtMs ?: 0) <= nowMs - LoRaText.HOUR_MS && (it.heardAtMs ?: 0) > nowMs - LoRaText.DAY_MS }
        val conversations = conversationRows(radio, data, nowMs)
        val noDevice = radio.phase == RadioPhase.NoDevice
        return LoRaHomeState(
            chip = chip(radio),
            isEmpty = noDevice && conversations.isEmpty() && people.isEmpty() && data.groups.none { !it.isPublic },
            isBoardFull = radio.engine.boardFull,
            conversations = conversations,
            contactsInRange = inRange.map { contactRow(it, nowMs) },
            outOfRangeCount = people.size - inRange.size,
            // D178: no public groups — Public / #hashtag rows are never listed
            privateGroups = data.groups.filterNot { it.isPublic }.map { groupRow(it, data, nowMs) },
            networkLastHour = lastHour.map { networkRow(it, nowMs) },
            networkLastDay = lastDay.map { networkRow(it, nowMs) },
            networkOlderCount = network.size - lastHour.size - lastDay.size,
        )
    }

    /** People and migrated read-only conversations with messages, most recent first (groups are in „Skupiny“). */
    private fun conversationRows(radio: RadioState, data: LoRaData, nowMs: Long): List<LoRaConversationRowState> =
        data.conversations.mapNotNull { c ->
            if (ConversationId.groupSecret(c.id) != null) return@mapNotNull null
            val last = data.lastMessages[c.id] ?: return@mapNotNull null
            val status = if (!last.outgoing) {
                LoRaRowStatus.None
            } else {
                when (last.state) {
                    LoRaMessageState.Delivered -> LoRaRowStatus.Delivered
                    LoRaMessageState.Unconfirmed, LoRaMessageState.Failed -> LoRaRowStatus.Unconfirmed
                    LoRaMessageState.Queued -> if (radio.isReady) LoRaRowStatus.None else LoRaRowStatus.Waiting
                    else -> LoRaRowStatus.None
                }
            }
            last.displayMs to LoRaConversationRowState(
                id = c.id,
                title = title(c.id, data),
                avatar = LoRaAvatarKind.Person,
                preview = if (last.outgoing) s.get(R.string.gsec_lora_you_prefix, last.text) else last.text,
                status = status,
                time = text.conversationTime(last.displayMs, nowMs),
                unread = c.unread,
            )
        }.sortedByDescending { it.first }.map { it.second }

    private fun groupRow(group: GroupRow, data: LoRaData, nowMs: Long): LoRaConversationRowState {
        val id = ConversationId.group(group.secretHex)
        val last = data.lastMessages[id]
        val preview = last?.let {
            when {
                it.outgoing -> s.get(R.string.gsec_lora_you_prefix, it.text)
                it.senderName != null -> "${it.senderName}: ${it.text}"
                else -> it.text
            }
        }
        return LoRaConversationRowState(
            id = id,
            title = group.name,
            avatar = if (group.kind == LoRaGroupKind.Private) LoRaAvatarKind.PrivateGroup else LoRaAvatarKind.PublicGroup,
            preview = preview,
            time = last?.let { text.conversationTime(it.displayMs, nowMs) },
            unread = data.conversations.firstOrNull { it.id == id }?.unread ?: 0,
            caption = when (group.kind) {
                LoRaGroupKind.Private -> null
                LoRaGroupKind.Public -> s.get(R.string.gsec_lora_groups_public_caption)
                LoRaGroupKind.Hashtag -> s.get(R.string.gsec_lora_groups_hashtag_caption)
            },
        )
    }

    fun contactRow(contact: ContactRow, nowMs: Long): LoRaContactRowState = LoRaContactRowState(
        id = contact.publicKey,
        title = contact.displayName,
        heard = text.heard(contact.heardAtMs, nowMs),
        route = text.route(contact.route),
        isDirect = contact.route == LoRaRoute.Direct,
    )

    fun networkRow(contact: ContactRow, nowMs: Long): LoRaNetworkRowState {
        val (typeText, avatar) = when (LoRaNodeType.of(contact.type)) {
            LoRaNodeType.Room -> s.get(R.string.gsec_lora_type_room) to LoRaAvatarKind.RoomServer
            LoRaNodeType.Sensor -> s.get(R.string.gsec_lora_type_sensor) to LoRaAvatarKind.Sensor
            else -> s.get(R.string.gsec_lora_type_repeater) to LoRaAvatarKind.Repeater
        }
        var detail = typeText
        var bars: Int? = null
        contact.advertHops?.let { hops ->
            if (hops == 0) {
                contact.advertSnr?.let { snr ->
                    val signal = LoRaText.signalOf(snr)
                    detail += " · " + text.signalText(signal)
                    bars = LoRaText.signalBars(signal)
                }
                detail += " · " + s.get(R.string.gsec_lora_in_direct_range)
            } else {
                detail += " · " + s.plural(R.plurals.gsec_lora_route_hops, hops, hops)
            }
        }
        return LoRaNetworkRowState(contact.publicKey, contact.displayName, avatar, detail, bars, text.networkTime(contact.heardAtMs, nowMs))
    }

    fun title(conversationId: String, data: LoRaData): String {
        ConversationId.contactKey(conversationId)?.let { key ->
            return data.contacts.firstOrNull { it.publicKey == key }?.displayName ?: key.take(12)
        }
        ConversationId.groupSecret(conversationId)?.let { secret ->
            return data.groups.firstOrNull { it.secretHex == secret }?.name ?: secret.take(8)
        }
        val rest = conversationId.removePrefix("p:")
        if (rest.startsWith("room:")) return data.roomNames[rest.removePrefix("room:")] ?: "📡 LoRa"
        if (rest.startsWith("slot")) return "📡 LoRa"
        return rest
    }

    // endregion

    // region conversation

    fun conversation(
        id: String,
        messages: List<MessageRow>,
        radio: RadioState,
        data: LoRaData,
        allGroups: List<GroupRow>,
        nowMs: Long,
    ): LoRaConversationScreenState {
        var subtitle = "📡 LoRa"
        var avatar = LoRaAvatarKind.Person
        val contactKey = ConversationId.contactKey(id)
        val groupSecret = ConversationId.groupSecret(id)
        val group = groupSecret?.let { g -> allGroups.firstOrNull { it.secretHex == g } }
        if (contactKey != null) {
            data.contacts.firstOrNull { it.publicKey == contactKey }?.let {
                subtitle = s.get(R.string.gsec_lora_conv_subtitle, text.heard(it.heardAtMs, nowMs) + " · " + text.route(it.route))
            }
        } else if (groupSecret != null) {
            when (group?.kind ?: LoRaGroupKind.Private) {
                LoRaGroupKind.Private -> {
                    subtitle = s.get(R.string.gsec_lora_group_subtitle_private)
                    avatar = LoRaAvatarKind.PrivateGroup
                }
                LoRaGroupKind.Public -> {
                    subtitle = s.get(R.string.gsec_lora_group_subtitle_public)
                    avatar = LoRaAvatarKind.PublicGroup
                }
                LoRaGroupKind.Hashtag -> {
                    subtitle = s.get(R.string.gsec_lora_group_subtitle_hashtag)
                    avatar = LoRaAvatarKind.PublicGroup
                }
            }
        }
        val title = group?.name ?: title(id, data)
        val nodeName = radio.engine.selfInfo?.name
        return LoRaConversationScreenState(
            id = id,
            title = title,
            avatar = avatar,
            subtitle = subtitle,
            bubbles = bubbles(messages, isGroup = groupSecret != null, isReady = radio.isReady, nowMs = nowMs),
            limit = LoRaTextLimit.limit(if (groupSecret != null) nodeName.orEmpty() else null),
            isWritable = contactKey != null || groupSecret != null,
            contactKey = contactKey,
        )
    }

    fun bubbles(messages: List<MessageRow>, isGroup: Boolean, isReady: Boolean, nowMs: Long): List<LoRaBubbleState> {
        var previous: Long? = null
        return messages.map { m ->
            val header = if (previous?.let { text.isSameDay(it, m.displayMs) } == true) null else text.dayHeader(m.displayMs, nowMs)
            previous = m.displayMs
            LoRaBubbleState(
                id = m.id,
                text = m.text,
                isOutgoing = m.outgoing,
                senderName = if (isGroup && !m.outgoing) m.senderName ?: "?" else null,
                time = text.clock(m.displayMs),
                status = if (m.outgoing) text.state(m, isReady) else null,
                isError = m.outgoing && (m.state == LoRaMessageState.Unconfirmed || m.state == LoRaMessageState.Failed),
                dayHeader = header,
            )
        }
    }

    // endregion

    // region profile, add, lists

    fun profile(contact: ContactRow, nowMs: Long): LoRaProfileState {
        val signal = contact.lastMsgSnr?.let { snr ->
            val level = LoRaText.signalOf(snr)
            LoRaSignalState(s.get(R.string.gsec_lora_profile_signal_value, text.decimal(snr)), text.signalWord(level), LoRaText.signalBars(level))
        }
        val user = contact.gsecUserId?.let { id -> "@" + if (id.startsWith("@")) id.drop(1).substringBefore(':') else id }
        return LoRaProfileState(
            publicKey = contact.publicKey,
            title = contact.displayName,
            subtitle = s.get(R.string.gsec_lora_profile_subtitle, text.heard(contact.heardAtMs, nowMs)),
            lastHeard = text.lastHeard(contact.heardAtMs, nowMs),
            route = text.route(contact.route),
            routeExplanation = text.routeExplanation(contact.route),
            signal = signal,
            gsecUser = user,
            isSaved = contact.isSaved,
        )
    }

    fun add(radio: RadioState, data: LoRaData, nowMs: Long): LoRaAddState {
        val heard = data.contacts
            .filter { it.type == LoRaNodeType.Chat.value && !it.isSaved && !LoRaTime.isOutOfRange(it.heardAtMs, nowMs) }
            .sortedByDescending { it.heardAtMs ?: 0 }
            .map { c ->
                val row = contactRow(c, nowMs)
                c.advertHops?.let { hops ->
                    val route = if (hops == 0) LoRaRoute.Direct else LoRaRoute.Hops(hops)
                    row.copy(route = text.route(route), isDirect = hops == 0)
                } ?: row
            }
        val self = radio.engine.selfInfo
        return LoRaAddState(
            heardNearby = heard,
            ownContactLink = self?.let { LoRaQr.contact(it.name, it.publicKeyHex) },
            isReady = radio.isReady,
        )
    }

    fun outOfRange(data: LoRaData, nowMs: Long): LoRaOutOfRangeState {
        val people = people(data).filter { LoRaTime.isOutOfRange(it.heardAtMs, nowMs) }.sortedByDescending { it.heardAtMs ?: 0 }
        val withConversation = data.lastMessages.keys.mapNotNull { ConversationId.contactKey(it) }.toSet()
        val cleanup = people.filter {
            it.publicKey in data.boardContactKeys && it.publicKey !in withConversation &&
                it.heardAtMs.let { h -> h == null || nowMs - h > LoRaTime.THIRTY_DAYS_MS }
        }
        return LoRaOutOfRangeState(people.map { contactRow(it, nowMs) }, cleanup.map { it.publicKey })
    }

    fun olderNetwork(data: LoRaData, nowMs: Long): List<LoRaNetworkRowState> =
        network(data).filter { (it.heardAtMs ?: 0) <= nowMs - LoRaText.DAY_MS }.map { networkRow(it, nowMs) }

    fun savedPeople(data: LoRaData, nowMs: Long): List<LoRaContactRowState> =
        people(data).sortedBy { it.displayName.lowercase() }.map { contactRow(it, nowMs) }

    // endregion
}
