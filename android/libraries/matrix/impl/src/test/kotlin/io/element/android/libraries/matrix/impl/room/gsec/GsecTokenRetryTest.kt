/*
 * GSEC (R-2701-UX QA): gsec HTTP calls retry once after a token refresh on 401.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.matrix.impl.room.gsec

import com.google.common.truth.Truth.assertThat
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertThrows
import org.junit.Test

class GsecTokenRetryTest {
    @Test
    fun `a 401 refreshes the token and retries once with the new one`() = runTest {
        var token = "old"
        val used = mutableListOf<String>()
        val result = gsecRetryOnUnauthorized(
            call = {
                used += token
                if (token == "old") throw GsecUnauthorizedException("HTTP 401") else "ok"
            },
            currentToken = { token },
            refresh = { token = "new" },
        )
        assertThat(result).isEqualTo("ok")
        assertThat(used).containsExactly("old", "new").inOrder()
    }

    @Test
    fun `a second 401 is not retried again`() = runTest {
        var calls = 0
        assertThrows(GsecUnauthorizedException::class.java) {
            kotlinx.coroutines.runBlocking {
                gsecRetryOnUnauthorized(
                    call = { calls++; throw GsecUnauthorizedException("HTTP 401") },
                    currentToken = { "same" },
                    refresh = {},
                    maxWaitMs = 500,
                    stepMs = 100,
                )
            }
        }
        assertThat(calls).isEqualTo(2)
    }

    @Test
    fun `other results pass through without a refresh`() = runTest {
        var refreshed = false
        val result = gsecRetryOnUnauthorized(call = { "body" }, currentToken = { "t" }, refresh = { refreshed = true })
        assertThat(result).isEqualTo("body")
        assertThat(refreshed).isFalse()
    }
}
