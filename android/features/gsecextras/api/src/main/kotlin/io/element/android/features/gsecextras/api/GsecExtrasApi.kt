/*
 * GSEC (EDITIONS, b4): the optional extras of the "full" edition (web download, Geopot OS), behind neutral names.
 * The full edition implements them in features/lora (LoRa over gSecCore); the "play" edition (Google Play) binds the
 * no-op implementations of features/gsecextras/noop, so none of that code or UI is in the play build.
 *
 * - [GsecExtrasService] (session scope): started with the session; [GsecExtrasService.MigrationNotice] a one-time
 *   dialog on top of the logged-in screens.
 * - [GsecHiddenEventIntake] (room scope): hidden notices seen in a room timeline (they never become timeline items).
 * - [GsecExtraTabUi]: the extra tab of the home screen.
 * - [GsecExtraOpenRequests]: a notification asks to open the extra tab (and a conversation in it).
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecextras.api

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

interface GsecExtrasService {
    /** Called once when the session's UI starts (LoggedInFlowNode). Idempotent. */
    fun start()

    /** The one-time "LoRa now uses gSecCore" dialog, shown on top of the logged-in screens. */
    @Composable
    fun MigrationNotice()

    companion object {
        val None = object : GsecExtrasService {
            override fun start() = Unit

            @Composable
            override fun MigrationNotice() = Unit
        }
    }
}

interface GsecHiddenEventIntake {
    /** A hidden LoRa notice (card or channel share, full event JSON) of this room's timeline. */
    fun onHiddenEvent(eventJson: String?, senderId: String, originServerTs: Long)

    companion object {
        val None = object : GsecHiddenEventIntake {
            override fun onHiddenEvent(eventJson: String?, senderId: String, originServerTs: Long) = Unit
        }
    }
}

/** The extra tab of the home screen (full edition: LoRa), with its own back stack. */
interface GsecExtraTabUi {
    @Composable
    fun HomeTab(contentPadding: PaddingValues, modifier: Modifier)

    /**
     * True while the tab shows a screen above its root (conversation, contact, add, …). The home hides its floating
     * bottom bar then, like the iPhone hides the tab bar on pushed screens, so the bar never covers the composer.
     */
    @Composable
    fun isShowingSubScreen(): Boolean = false

    companion object {
        val None = object : GsecExtraTabUi {
            @Composable
            override fun HomeTab(contentPadding: PaddingValues, modifier: Modifier) = Unit
        }
    }
}

/** Provided by the logged-in flow. */
val LocalGsecExtraTabUi = staticCompositionLocalOf { GsecExtraTabUi.None }

/** One request to open the LoRa tab; [conversationId] (`c:…` / `g:…`) also opens that conversation. */
data class GsecExtraOpenRequest(val conversationId: String?, val id: Long = System.nanoTime())

/** App-wide: set from a notification tap, consumed by the home screen (tab) and the LoRa tab (conversation). */
object GsecExtraOpenRequests {
    const val EXTRA_CONVERSATION = "gsec_extra_conversation"
    const val EXTRA_OPEN_TAB = "gsec_extra_tab"

    private val _pending = MutableStateFlow<GsecExtraOpenRequest?>(null)
    val pending: StateFlow<GsecExtraOpenRequest?> = _pending.asStateFlow()

    fun request(conversationId: String?) {
        _pending.value = GsecExtraOpenRequest(conversationId)
    }

    /** The home screen selected the tab. */
    fun tabShown(request: GsecExtraOpenRequest) {
        if (request.conversationId == null) _pending.compareAndSet(request, null)
    }

    /** The LoRa tab opened the conversation. */
    fun consumed(request: GsecExtraOpenRequest) {
        _pending.compareAndSet(request, null)
    }
}
