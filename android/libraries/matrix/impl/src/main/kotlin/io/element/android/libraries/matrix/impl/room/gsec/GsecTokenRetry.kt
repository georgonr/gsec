/*
 * GSEC (R-2701-UX QA): gsec's own HTTP calls (createRoom with initial state, raw state reads) use the session's access
 * token directly. MAS tokens expire every few minutes and only the SDK's own requests refresh them, so a call made
 * just after expiry failed with 401 M_UNKNOWN_TOKEN. On a 401 the SDK is made
 * to refresh (an authenticated SDK request), then the call is retried once with the new token.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.matrix.impl.room.gsec

import io.element.android.libraries.core.extensions.runCatchingExceptions
import kotlinx.coroutines.delay
import org.matrix.rustcomponents.sdk.Client

/** A gsec HTTP call got 401: the access token is no longer active. */
internal class GsecUnauthorizedException(message: String) : IllegalStateException(message)

internal suspend fun <T> Client.gsecWithFreshToken(call: () -> T): T = gsecRetryOnUnauthorized(
    call = call,
    currentToken = { session().accessToken },
    refresh = { runCatchingExceptions { getProfile(userId()) } },
)

/** Testable core: [call]; on [GsecUnauthorizedException] [refresh], wait (≤ [maxWaitMs]) for a new token, call again. */
internal suspend fun <T> gsecRetryOnUnauthorized(
    call: () -> T,
    currentToken: () -> String,
    refresh: suspend () -> Unit,
    maxWaitMs: Long = 10_000,
    stepMs: Long = 250,
): T {
    try {
        return call()
    } catch (e: GsecUnauthorizedException) {
        val old = currentToken()
        refresh()
        var waited = 0L
        while (currentToken() == old && waited < maxWaitMs) {
            delay(stepMs)
            waited += stepMs
        }
        return call()
    }
}
