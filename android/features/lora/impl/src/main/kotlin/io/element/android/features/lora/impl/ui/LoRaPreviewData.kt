/*
 * GSEC (LORA-PHASE2): realistic sample data of the LoRa previews / screenshots — the same as the iPhone snapshot tests
 * (GSecCoreUISnapshotTests/LoRaScreenSnapshotTests.swift), in English.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.ui

import io.element.android.libraries.gseccore.LoRaQr

internal object LoRaPreviewData {
    const val DEVICE = "Geo Blue"
    val janaKey = "a1".repeat(32)

    val chip = LoRaChipState(DEVICE, LoRaDevicePhase.Connected)

    val conversations = listOf(
        LoRaConversationRowState("c:1", "Jana", preview = "At the cabin, no signal here", time = "14:32", unread = 2),
        LoRaConversationRowState("c:2", "Peter Kovac", preview = "You: I'll be there in 20 minutes", status = LoRaRowStatus.Delivered, time = "12:05"),
        LoRaConversationRowState("c:3", "Mom", preview = "You: Let me know when you arrive", status = LoRaRowStatus.Unconfirmed, time = "Yesterday"),
        LoRaConversationRowState("c:4", "Mountain rescue", preview = "Weather gets worse after 4 pm", time = "8 Dec"),
    )

    val contacts = listOf(
        LoRaContactRowState("k1", "Jana", "3 min ago", "direct", isDirect = true),
        LoRaContactRowState("k2", "Peter Kovac", "18 min ago", "via 2 repeaters"),
        LoRaContactRowState("k3", "Zuzka", "5 h ago", "via 1 repeater"),
        LoRaContactRowState("k4", "Marek", "9 h ago", "route is found with the first message"),
    )

    val outOfRange = LoRaOutOfRangeState(
        rows = listOf(
            LoRaContactRowState("o1", "Mom", "2 days ago (8 Dec)", "via 3 repeaters"),
            LoRaContactRowState("o2", "Ivan from Krivan", "28 Nov", "route is found with the first message"),
            LoRaContactRowState("o3", "Lucia", "2 Oct", "direct", isDirect = true),
        ),
        cleanupKeys = listOf("o2", "o3"),
    )

    val privateGroups = listOf(
        LoRaConversationRowState("g:1", "Family", LoRaAvatarKind.PrivateGroup, "Mom: Dinner at seven", time = "15:10", unread = 3),
        LoRaConversationRowState("g:2", "Chopok cabin", LoRaAvatarKind.PrivateGroup, "You: The key is under the mat", time = "Yesterday"),
    )

    val networkHour = listOf(
        LoRaNetworkRowState("n1", "Kamzik RPT", LoRaAvatarKind.Repeater, "Repeater · strong signal · directly in range", bars = 3, time = "4 min ago"),
        LoRaNetworkRowState("n2", "Bratislava Room", LoRaAvatarKind.RoomServer, "Room server · via 2 repeaters", time = "12 min ago"),
        LoRaNetworkRowState("n3", "Meteo Koliba", LoRaAvatarKind.Sensor, "Sensor · weak signal · directly in range", bars = 1, time = "40 min ago"),
    )

    val networkDay = listOf(
        LoRaNetworkRowState("n4", "Devin RPT", LoRaAvatarKind.Repeater, "Repeater · via 1 repeater", time = "at 10:14"),
    )

    val home = LoRaHomeState(
        chip = chip,
        conversations = conversations,
        contactsInRange = contacts,
        outOfRangeCount = 3,
        privateGroups = privateGroups,
        networkLastHour = networkHour,
        networkLastDay = networkDay,
        networkOlderCount = 7,
    )

    val conversation = LoRaConversationScreenState(
        id = "c:$janaKey",
        title = "Jana",
        avatar = LoRaAvatarKind.Person,
        subtitle = "📡 LoRa · 3 min ago · direct",
        bubbles = listOf(
            LoRaBubbleState("1", "Hi, are you up at the cabin yet?", isOutgoing = false, time = "14:05", dayHeader = "Today"),
            LoRaBubbleState("2", "Yes, we just arrived. No signal here, I'm writing via LoRa.", isOutgoing = true, time = "14:12", status = "Delivered in 4 s ✓✓"),
            LoRaBubbleState("3", "Great! We leave for Chopok tomorrow morning, will you join?", isOutgoing = false, time = "14:20"),
            LoRaBubbleState("4", "Sure, at eight by the cable car.", isOutgoing = true, time = "14:28", status = "Delivered ✓✓"),
            LoRaBubbleState("5", "At the cabin, no signal here", isOutgoing = false, time = "14:32"),
            LoRaBubbleState("6", "Bring a headlamp 🔦", isOutgoing = true, time = "14:33", status = "Sent, waiting for confirmation (attempt 2)…"),
            LoRaBubbleState("7", "Do you have a map with you?", isOutgoing = true, time = "14:41", status = "Unconfirmed – probably out of range", isError = true),
        ),
        limit = 160,
        contactKey = janaKey,
    )

    val groupConversation = LoRaConversationScreenState(
        id = "g:2",
        title = "Chopok cabin",
        avatar = LoRaAvatarKind.PrivateGroup,
        subtitle = "🔒 Private group",
        bubbles = listOf(
            LoRaBubbleState("1", "It's windy on Rysy, careful on the ridge.", isOutgoing = false, senderName = "Ivan", time = "09:12", dayHeader = "10 Dec"),
            LoRaBubbleState("2", "Thanks, we're going via Popradske pleso.", isOutgoing = true, time = "09:20", status = "Sent"),
        ),
        limit = 147,
    )

    val profile = LoRaProfileState(
        publicKey = janaKey,
        title = "Jana",
        subtitle = "📡 LoRa contact · 3 min ago",
        lastHeard = "today 14:29",
        route = "direct",
        routeExplanation = "Messages go directly, without repeaters.",
        signal = LoRaSignalState("SNR 6.5 dB", "strong", 3),
        gsecUser = "@jana",
    )

    val device = LoRaDeviceState(
        name = DEVICE,
        phase = LoRaDevicePhase.Connected,
        battery = "82%",
        reception = LoRaReceptionState("good", 3),
        background = true,
        myName = "Jano",
        radio = "869.618 MHz · BW 62.5 kHz · SF 7 · CR 5",
        firmware = "v1.19.0-gseccore.1 (10 Dec 2026)",
        voltage = "4.04 V",
        contactsCapacity = "Contacts on the device: 23 of 350",
        groupsCapacity = "Groups on the device: 3 of 8",
    )

    val add = LoRaAddState(
        heardNearby = listOf(
            LoRaContactRowState("h1", "Tomas", "2 min ago", "direct", isDirect = true),
            LoRaContactRowState("h2", "Hiker 42", "25 min ago", "via 2 repeaters"),
        ),
        ownContactLink = LoRaQr.contact("Jano", janaKey),
        isReady = true,
    )

    val foundDevices = listOf(
        LoRaFoundDevice("AA:BB:CC:DD:EE:01", "Geo Blue", -58),
        LoRaFoundDevice("AA:BB:CC:DD:EE:02", "Heltec V3", -81),
    )

    val gsecRooms = listOf(
        LoRaGsecRoomState("!a", "Jana Novakova"),
        LoRaGsecRoomState("!b", "Peter Kovac"),
        LoRaGsecRoomState("!c", "Zuzana"),
    )
}
