/*
 * GSEC (R-2612): the session services of the gsec L2 features, reachable from GsecL2bActivity (outside the session
 * graph). The session on screen is the one whose home screen last ran GsecL2bService.runWhileVisible.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.gsecl2b.impl

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import io.element.android.libraries.matrix.api.core.SessionId
import java.util.concurrent.ConcurrentHashMap

@SingleIn(AppScope::class)
@Inject
class GsecL2bRegistry {
    private val sessions = ConcurrentHashMap<SessionId, DefaultGsecL2bService>()

    @Volatile
    private var current: SessionId? = null

    fun register(service: DefaultGsecL2bService) {
        sessions[service.client.sessionId] = service
        if (current == null) current = service.client.sessionId
    }

    fun markCurrent(service: DefaultGsecL2bService) {
        sessions[service.client.sessionId] = service
        current = service.client.sessionId
    }

    /** GSEC (R-2701): the service of [sessionId] if it runs (the notifications read its custom names). */
    fun session(sessionId: SessionId): DefaultGsecL2bService? = sessions[sessionId]

    fun current(): DefaultGsecL2bService? = current?.let(sessions::get) ?: sessions.values.firstOrNull()
}
