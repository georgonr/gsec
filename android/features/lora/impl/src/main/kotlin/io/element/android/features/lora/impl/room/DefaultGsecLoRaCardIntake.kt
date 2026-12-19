/*
 * GSEC (LORA-PHASE2): key cards of a room's timeline (spec §8). The messages module hides "📡 gsec LoRa" notices with
 * the card / channel key before a timeline item is made and hands them here; a card is accepted when the rules allow
 * (encrypted DM, sender = card owner, not me, newer card). Opening a DM also sends this phone's card there.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl.room

import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import io.element.android.features.gsecextras.api.GsecHiddenEventIntake
import io.element.android.features.lora.impl.LoRaSession
import io.element.android.libraries.di.RoomScope
import io.element.android.libraries.di.annotations.SessionCoroutineScope
import io.element.android.libraries.matrix.api.room.JoinedRoom
import io.element.android.libraries.gseccore.GsecLoRaEvents
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

@ContributesBinding(RoomScope::class)
@Inject
class DefaultGsecLoRaCardIntake(
    private val room: JoinedRoom,
    private val session: LoRaSession,
    @SessionCoroutineScope private val scope: CoroutineScope,
) : GsecHiddenEventIntake {
    init {
        session.onDmOpened(room.roomId, room.info())
    }

    override fun onHiddenEvent(eventJson: String?, senderId: String, originServerTs: Long) {
        val card = GsecLoRaEvents.parseCard(eventJson) ?: return
        scope.launch { session.onCard(room.roomId, room.info(), card, senderId, originServerTs) }
    }
}
