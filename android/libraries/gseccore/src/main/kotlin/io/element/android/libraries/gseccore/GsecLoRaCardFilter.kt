/*
 * GSEC (LORA-PHASE2, spec §18 D1): the hidden LoRa key-exchange card (an m.notice whose body starts with
 * "📡 gsec LoRa", spec §8; old `eu.geopot.gsec.meshcore_channel` notices too) never shows up outside the timeline:
 * not as the room-list preview, not as an unread message and never as a notification. The room list and the push
 * resolver only see the msgtype and the body, so this is the same first check [GsecLoRaEvents.isHiddenEvent] makes
 * (gsec can't send an m.notice, so a person's message never matches). Same rule as iOS `GsecLoRaCardFilter`.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import io.element.android.libraries.core.GsecHiddenNotices

// GSEC (EDITIONS, b4): moved to libraries/core (GsecHiddenNotices) so the play edition needs no gseccore
object GsecLoRaCardFilter {
    fun isCard(isNotice: Boolean, body: String?): Boolean = GsecHiddenNotices.isCard(isNotice, body)

    fun unreadMessagesCount(count: Long, latestIsIncomingCard: Boolean): Long =
        GsecHiddenNotices.unreadMessagesCount(count, latestIsIncomingCard)
}
