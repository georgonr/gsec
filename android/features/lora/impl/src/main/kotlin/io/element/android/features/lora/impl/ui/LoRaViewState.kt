/*
 * GSEC (LORA-PHASE2): the view state of the LoRa screens (spec §12, mockups 01–09). Same model as the iPhone
 * (GSecCoreUI/LoRaState.swift): plain texts, ready to draw; the mapping from the database is LoRaMapper.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import androidx.compose.runtime.Immutable

enum class LoRaSegment { Conversations, Contacts, Groups, Network }

enum class LoRaDevicePhase { NoDevice, Connecting, Connected, Disconnected, BluetoothOff, PairingFailed }

@Immutable
data class LoRaChipState(val deviceName: String, val phase: LoRaDevicePhase)

enum class LoRaAvatarKind { Person, PrivateGroup, PublicGroup, Repeater, RoomServer, Sensor }

enum class LoRaRowStatus { None, Delivered, Unconfirmed, Waiting }

@Immutable
data class LoRaConversationRowState(
    val id: String,
    val title: String,
    val avatar: LoRaAvatarKind = LoRaAvatarKind.Person,
    val preview: String? = null,
    val status: LoRaRowStatus = LoRaRowStatus.None,
    val time: String? = null,
    val unread: Int = 0,
    /** The yellow pill of public groups ("Anyone in range can read"). */
    val caption: String? = null,
)

@Immutable
data class LoRaContactRowState(
    /** The public key (hex). */
    val id: String,
    val title: String,
    val heard: String,
    val route: String,
    val isDirect: Boolean = false,
)

@Immutable
data class LoRaNetworkRowState(
    val id: String,
    val title: String,
    val avatar: LoRaAvatarKind,
    val detail: String,
    /** Signal bars 1…3, only for nodes heard directly. */
    val bars: Int? = null,
    val time: String? = null,
)

@Immutable
data class LoRaHomeState(
    val chip: LoRaChipState? = null,
    val isEmpty: Boolean = false,
    val isBoardFull: Boolean = false,
    val conversations: List<LoRaConversationRowState> = emptyList(),
    val contactsInRange: List<LoRaContactRowState> = emptyList(),
    val outOfRangeCount: Int = 0,
    val privateGroups: List<LoRaConversationRowState> = emptyList(),
    val networkLastHour: List<LoRaNetworkRowState> = emptyList(),
    val networkLastDay: List<LoRaNetworkRowState> = emptyList(),
    val networkOlderCount: Int = 0,
)

@Immutable
data class LoRaBubbleState(
    val id: String,
    val text: String,
    val isOutgoing: Boolean,
    /** Group messages from others: the (unverified) name. */
    val senderName: String? = null,
    val time: String,
    /** The send state under an outgoing bubble (§3.1). */
    val status: String? = null,
    /** unconfirmed / failed: light orange bubble, red status and "Retry". */
    val isError: Boolean = false,
    /** "Today", "Yesterday", "6 Dec" above the first message of a day. */
    val dayHeader: String? = null,
)

@Immutable
data class LoRaConversationScreenState(
    val id: String,
    val title: String,
    val avatar: LoRaAvatarKind,
    val subtitle: String,
    val bubbles: List<LoRaBubbleState>,
    /** Bytes (§3.6). */
    val limit: Int,
    val isWritable: Boolean = true,
    val contactKey: String? = null,
)

@Immutable
data class LoRaSignalState(val value: String, val word: String, val bars: Int)

@Immutable
data class LoRaProfileState(
    val publicKey: String,
    val title: String,
    val subtitle: String,
    val lastHeard: String,
    val route: String,
    val routeExplanation: String,
    val signal: LoRaSignalState? = null,
    /** "@jana" when the keys came from gsec. */
    val gsecUser: String? = null,
    val isSaved: Boolean = true,
)

@Immutable
data class LoRaReceptionState(val word: String, val bars: Int)

@Immutable
data class LoRaDeviceState(
    val name: String?,
    val phase: LoRaDevicePhase,
    val battery: String? = null,
    val reception: LoRaReceptionState? = null,
    /** Android: the connected-device service runs (§12.10 "In the background"). */
    val background: Boolean = true,
    val myName: String? = null,
    val radio: String? = null,
    val firmware: String? = null,
    val voltage: String? = null,
    val contactsCapacity: String? = null,
    val groupsCapacity: String? = null,
    val notice: String? = null,
)

@Immutable
data class LoRaAddState(
    val heardNearby: List<LoRaContactRowState> = emptyList(),
    val ownContactLink: String? = null,
    val isReady: Boolean = false,
)

@Immutable
data class LoRaOutOfRangeState(
    val rows: List<LoRaContactRowState> = emptyList(),
    val cleanupKeys: List<String> = emptyList(),
)

@Immutable
data class LoRaGsecRoomState(val id: String, val name: String)

@Immutable
data class LoRaFoundDevice(val address: String, val name: String, val rssi: Int)
