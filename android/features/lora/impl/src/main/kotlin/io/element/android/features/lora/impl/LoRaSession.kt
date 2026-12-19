/*
 * GSEC (LORA-CORE, LORA-PHASE2): LoRa for one gsec account (session scope) — the Matrix side only (spec §8):
 *  - tells the app-wide [LoRaManager] which account's LoRa data the board uses;
 *  - key cards: when the board is ready, this phone's card (board pubkey + node name + mxid, format v1 unchanged) goes
 *    into the ≤ 30 most recent encrypted DMs that have not got a card with the CURRENT pubkey yet, and into a DM when
 *    it is opened; cards of others (seen in DM timelines, hidden there) are accepted into LoRa contacts;
 *  - "Choose from gSec contacts" (send the card into a chosen DM), "Message via the internet" (open the DM);
 *  - the one-time Meshtastic migration notice.
 * LoRa messages never go to Matrix; channel shares are no longer sent nor taken in.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl

import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.res.stringResource
import androidx.core.net.toUri
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import io.element.android.features.gsecextras.api.GsecExtrasService
import io.element.android.libraries.deeplink.api.DeepLinkCreator
import io.element.android.libraries.designsystem.components.dialogs.ErrorDialog
import io.element.android.libraries.di.SessionScope
import io.element.android.libraries.di.annotations.ApplicationContext
import io.element.android.libraries.di.annotations.SessionCoroutineScope
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.RoomId
import io.element.android.libraries.matrix.api.core.UserId
import io.element.android.libraries.matrix.api.room.RoomInfo
import io.element.android.libraries.matrix.api.room.gsec.GsecRoomSettingsService
import io.element.android.libraries.gseccore.LoRaEventRules
import io.element.android.libraries.gseccore.MeshCoreCard
import io.element.android.libraries.gseccore.GSecCoreProtocol
import io.element.android.libraries.gseccore.GsecLoRaEvents
import io.element.android.libraries.gseccore.Utf8
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

/** An encrypted DM the card can go to ("Choose from gSec contacts"). */
data class GsecDm(val roomId: String, val name: String, val userId: String?)

@SingleIn(SessionScope::class)
@ContributesBinding(SessionScope::class)
@Inject
class LoRaSession(
    @ApplicationContext private val context: Context,
    @SessionCoroutineScope private val scope: CoroutineScope,
    private val matrixClient: MatrixClient,
    val manager: LoRaManager,
    private val roomSettingsService: GsecRoomSettingsService,
    private val deepLinkCreator: DeepLinkCreator,
) : GsecExtrasService {
    private val me = matrixClient.sessionId.value
    private val cardMutex = Mutex()
    private var started = false

    override fun start() {
        synchronized(this) {
            if (started) return
            started = true
        }
        scope.launch {
            manager.useAccount(me)
            manager.ensureStarted()
            manager.state.map { it.isReady to it.engine.selfInfo?.publicKeyHex }.distinctUntilChanged()
                .onEach { (ready, pubkey) -> if (ready && pubkey != null) sendCardsToRecentDms() }
                .launchIn(scope)
        }
    }

    @Composable
    override fun MigrationNotice() {
        val pending by manager.migrationPending.collectAsState()
        if (!pending) return
        ErrorDialog(
            title = stringResource(R.string.gsec_lora_migration_title),
            content = stringResource(R.string.gsec_lora_migration_body),
            submitText = stringResource(R.string.gsec_lora_got_it),
            onSubmit = manager::acknowledgeMigration,
        )
    }

    // MARK: cards out

    private fun isEligibleDm(info: RoomInfo): Boolean = info.isDirect && info.isEncrypted == true && info.joinedMembersCount <= 2L

    private suspend fun sendCardsToRecentDms() {
        val summaries = withTimeoutOrNull(15_000) { matrixClient.roomListService.allRooms.summaries.first { it.isNotEmpty() } } ?: return
        val dms = summaries.filter { isEligibleDm(it.info) }.sortedByDescending { it.latestEventTimestamp ?: 0L }.take(MAX_CARDS_PER_RUN)
        for (dm in dms) sendCardIfNeeded(dm.roomId, dm.info)
    }

    /** A DM was opened (its timeline is shown): send the card there if it has not got the current one. */
    fun onDmOpened(roomId: RoomId, info: RoomInfo) {
        if (!isEligibleDm(info)) return
        scope.launch { sendCardIfNeeded(roomId, info) }
    }

    private suspend fun sendCardIfNeeded(roomId: RoomId, info: RoomInfo): Boolean = cardMutex.withLock {
        val engine = manager.engine.value ?: return@withLock false
        val self = manager.state.value.takeIf { it.isReady }?.engine?.selfInfo ?: return@withLock false
        if (!isEligibleDm(info)) return@withLock false
        if (engine.cardsSent()[roomId.value] == self.publicKeyHex) return@withLock true
        val content = GsecLoRaEvents.cardContent(MeshCoreCard(self.publicKeyHex, Utf8.truncate(self.name, GSecCoreProtocol.MAX_NAME_BYTES), me))
        roomSettingsService.sendRawMessage(roomId, content).fold(
            onSuccess = {
                engine.markCardSent(roomId.value, self.publicKeyHex)
                Log.i(TAG, "card sent: room=${roomId.value.take(8)}… pubkey=${self.publicKeyHex.take(8)}…")
                true
            },
            onFailure = {
                Log.w(TAG, "card not sent: ${it.javaClass.simpleName}")
                false
            },
        )
    }

    // MARK: cards in

    /** A hidden card seen in a room timeline (spec §8 point 2). */
    suspend fun onCard(roomId: RoomId, info: RoomInfo, card: MeshCoreCard, sender: String, originServerTs: Long) {
        val engine = manager.engine.value ?: return
        val known = manager.store.value?.contact(card.pubkeyHex)?.gsecCardTs
        if (!LoRaEventRules.acceptCard(card, sender, me, info.isEncrypted == true, originServerTs, known, isDirect = isEligibleDm(info))) return
        if (engine.acceptCard(card.pubkeyHex, card.name, card.userId, roomId.value, originServerTs)) {
            Log.i(TAG, "card accepted: pubkey=${card.pubkeyHex.take(8)}… room=${roomId.value.take(8)}…")
        }
    }

    // MARK: gsec contacts

    suspend fun eligibleDms(): List<GsecDm> {
        val summaries = withTimeoutOrNull(5_000) { matrixClient.roomListService.allRooms.summaries.first { it.isNotEmpty() } }.orEmpty()
        return summaries.filter { isEligibleDm(it.info) }
            .sortedByDescending { it.latestEventTimestamp ?: 0L }
            .map { GsecDm(it.roomId.value, it.info.name ?: it.roomId.value, it.info.heroes.firstOrNull()?.userId?.value) }
    }

    /** "Choose from gSec contacts": the card goes into the DM now; the contact appears when the other card arrives. */
    suspend fun exchangeKeysIn(roomId: String): Boolean {
        val room = matrixClient.getRoom(RoomId(roomId)) ?: return false
        val info = room.use { it.info() }
        return sendCardIfNeeded(RoomId(roomId), info)
    }

    suspend fun displayNameOf(userId: String): String =
        runCatching { matrixClient.getProfile(UserId(userId)).getOrNull()?.displayName }.getOrNull()
            ?: userId.removePrefix("@").substringBefore(':')

    /** "Message via the internet": the DM in Chats (through the app's own deep link). */
    fun openRoom(roomId: String) {
        val link = deepLinkCreator.create(matrixClient.sessionId, RoomId(roomId), null, null)
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
            action = Intent.ACTION_VIEW
            data = link.toUri()
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        } ?: return
        context.startActivity(intent)
    }

    companion object {
        const val TAG = LoRaManager.TAG
        private const val MAX_CARDS_PER_RUN = 30
    }
}
