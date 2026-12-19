/*
 * GSEC (A-PUSH): gsec push as a push provider next to Firebase. Registers the Matrix pusher
 * (pushkey {PUSH_BASE}/{topic}, gateway {GATEWAY_URL}, the app_id of the FCM pusher via the
 * shared PusherSubscriber) and keeps the stream service running while an account uses it. Switching FCM ↔ gsec push
 * goes through DefaultPushService.registerWith, which removes the old provider's pusher first.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.pushproviders.gsecpush

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoSet
import io.element.android.libraries.matrix.api.MatrixClient
import io.element.android.libraries.matrix.api.core.SessionId
import io.element.android.libraries.pushproviders.api.Config
import io.element.android.libraries.pushproviders.api.Distributor
import io.element.android.libraries.pushproviders.api.PushProvider
import io.element.android.libraries.pushproviders.api.PusherSubscriber
import io.element.android.libraries.pushstore.api.clientsecret.PushClientSecret
import io.element.android.services.toolbox.api.strings.StringProvider

@ContributesIntoSet(AppScope::class)
class GsecPushProvider(
    private val store: GsecPushStore,
    private val pusherSubscriber: PusherSubscriber,
    private val pushClientSecret: PushClientSecret,
    private val controller: GsecPushController,
    private val stringProvider: StringProvider,
) : PushProvider {
    override val index = GsecPushConfig.INDEX
    override val name = GsecPushConfig.NAME
    override val supportMultipleDistributors = false

    private fun distributor() = Distributor(
        value = GsecPushConfig.DISTRIBUTOR_VALUE,
        name = stringProvider.getString(R.string.gsec_push_distributor_name),
    )

    /** Always available: needs nothing but the network. */
    override fun getDistributors(): List<Distributor> = listOf(distributor())

    override suspend fun registerWith(matrixClient: MatrixClient, distributor: Distributor): Result<Unit> {
        val clientSecret = pushClientSecret.getSecretForUser(matrixClient.sessionId)
        val topic = store.getOrCreateTopic(clientSecret)
        val pushKey = GsecPushConfig.pushKey(topic)
        val gateway = GsecPushConfig.gatewayUrl()
        // The base URL changed since the last registration (e.g. push.geopot.eu): remove the old pusher.
        val oldPushKey = store.registeredPushKey(clientSecret)
        if (oldPushKey != null && oldPushKey != pushKey) {
            pusherSubscriber.unregisterPusher(matrixClient, oldPushKey, store.registeredGateway(clientSecret) ?: gateway)
                .onFailure { GsecPushLog.w("old pusher not removed", it) }
        }
        store.setActive(clientSecret, true)
        controller.sync()
        GsecPushLog.i("registering pusher topic=${GsecPushLog.shortTopic(topic)}")
        return pusherSubscriber.registerPusher(matrixClient, pushKey, gateway)
            .onSuccess {
                store.setRegistered(clientSecret, pushKey, gateway)
                GsecPushLog.i("pusher registered topic=${GsecPushLog.shortTopic(topic)}")
            }
            .onFailure { GsecPushLog.w("pusher registration failed", it) }
    }

    override suspend fun getCurrentDistributorValue(sessionId: SessionId): String = GsecPushConfig.DISTRIBUTOR_VALUE

    override suspend fun getCurrentDistributor(sessionId: SessionId): Distributor = distributor()

    override suspend fun unregister(matrixClient: MatrixClient): Result<Unit> {
        val clientSecret = pushClientSecret.getSecretForUser(matrixClient.sessionId)
        val pushKey = store.registeredPushKey(clientSecret) ?: store.topic(clientSecret)?.let { GsecPushConfig.pushKey(it) }
        val result = if (pushKey == null) {
            Result.success(Unit)
        } else {
            pusherSubscriber.unregisterPusher(matrixClient, pushKey, store.registeredGateway(clientSecret) ?: GsecPushConfig.gatewayUrl())
        }
        return result.onSuccess {
            GsecPushLog.i("pusher removed, gsec push off for this account")
            store.setRegistered(clientSecret, null, null)
            store.setActive(clientSecret, false)
            controller.sync()
        }
    }

    override suspend fun onSessionDeleted(sessionId: SessionId) {
        val clientSecret = pushClientSecret.getSecretForUser(sessionId)
        store.remove(clientSecret)
        controller.sync()
    }

    override suspend fun getPushConfig(sessionId: SessionId): Config? {
        val clientSecret = pushClientSecret.getSecretForUser(sessionId)
        val topic = store.topic(clientSecret) ?: return null
        return Config(url = GsecPushConfig.gatewayUrl(), pushKey = GsecPushConfig.pushKey(topic))
    }

    override fun canRotateToken(): Boolean = false
}
