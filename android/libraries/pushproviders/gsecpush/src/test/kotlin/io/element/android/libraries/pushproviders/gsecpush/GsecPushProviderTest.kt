/*
 * GSEC (A-PUSH)
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.pushproviders.gsecpush

import com.google.common.truth.Truth.assertThat
import io.element.android.libraries.matrix.test.FakeMatrixClient
import io.element.android.libraries.push.test.FakePusherSubscriber
import io.element.android.libraries.pushproviders.api.Config
import io.element.android.libraries.pushstore.test.userpushstore.clientsecret.FakePushClientSecret
import io.element.android.services.toolbox.test.strings.FakeStringProvider
import io.element.android.tests.testutils.lambda.lambdaRecorder
import io.element.android.tests.testutils.lambda.value
import kotlinx.coroutines.test.runTest
import org.junit.Test

class GsecPushProviderTest {
    private var syncs = 0
    private val controller = object : GsecPushController {
        override fun sync() {
            syncs++
        }
    }

    private fun provider(
        store: GsecPushStore,
        registerPusherResult: (io.element.android.libraries.matrix.api.MatrixClient, String, String) -> Result<Unit> = { _, _, _ -> Result.success(Unit) },
        unregisterPusherResult: (io.element.android.libraries.matrix.api.MatrixClient, String, String) -> Result<Unit> = { _, _, _ -> Result.success(Unit) },
    ) = GsecPushProvider(
        store = store,
        pusherSubscriber = FakePusherSubscriber(registerPusherResult, unregisterPusherResult),
        pushClientSecret = FakePushClientSecret(getSecretForUserResult = { "cs" }),
        controller = controller,
        stringProvider = FakeStringProvider("gsec push"),
    )

    @Test
    fun `register creates the topic, registers the pusher on the gsec gateway and starts the stream`() = runTest {
        val store = InMemoryGsecPushStore()
        val register = lambdaRecorder<io.element.android.libraries.matrix.api.MatrixClient, String, String, Result<Unit>> { _, _, _ -> Result.success(Unit) }
        val provider = provider(store, registerPusherResult = register)
        val result = provider.registerWith(FakeMatrixClient(), provider.getDistributors().single())
        assertThat(result.isSuccess).isTrue()
        val topic = store.topic("cs")!!
        assertThat(topic).matches("up[A-Za-z0-9]{32}")
        register.assertions().isCalledOnce().with(
            io.element.android.tests.testutils.lambda.any(),
            value("https://chat.geopot.eu/_gsec/up/$topic"),
            value("https://geopot.eu/_matrix/push/v1/notify"),
        )
        assertThat(store.activeTopics()).containsExactly(topic)
        assertThat(syncs).isEqualTo(1)
        assertThat(provider.getPushConfig(FakeMatrixClient().sessionId))
            .isEqualTo(Config(url = "https://geopot.eu/_matrix/push/v1/notify", pushKey = "https://chat.geopot.eu/_gsec/up/$topic"))
    }

    @Test
    fun `the topic is generated once`() = runTest {
        val store = InMemoryGsecPushStore()
        val provider = provider(store)
        provider.registerWith(FakeMatrixClient(), provider.getDistributors().single())
        val topic = store.topic("cs")
        provider.registerWith(FakeMatrixClient(), provider.getDistributors().single())
        assertThat(store.topic("cs")).isEqualTo(topic)
    }

    @Test
    fun `an old pusher with another base is removed first`() = runTest {
        val store = InMemoryGsecPushStore().apply {
            topics["cs"] = "upAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
            setRegistered("cs", "https://old.example/upAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "https://old.example/_matrix/push/v1/notify")
        }
        val unregister = lambdaRecorder<io.element.android.libraries.matrix.api.MatrixClient, String, String, Result<Unit>> { _, _, _ -> Result.success(Unit) }
        val provider = provider(store, unregisterPusherResult = unregister)
        provider.registerWith(FakeMatrixClient(), provider.getDistributors().single())
        unregister.assertions().isCalledOnce().with(
            io.element.android.tests.testutils.lambda.any(),
            value("https://old.example/upAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"),
            value("https://old.example/_matrix/push/v1/notify"),
        )
    }

    @Test
    fun `unregister removes the pusher and stops the stream`() = runTest {
        val store = InMemoryGsecPushStore()
        val provider = provider(store)
        provider.registerWith(FakeMatrixClient(), provider.getDistributors().single())
        assertThat(provider.unregister(FakeMatrixClient()).isSuccess).isTrue()
        assertThat(store.activeTopics()).isEmpty()
        assertThat(store.registeredPushKey("cs")).isNull()
        assertThat(syncs).isEqualTo(2)
    }

    @Test
    fun `a failed unregister keeps gsec push running`() = runTest {
        val store = InMemoryGsecPushStore()
        val provider = provider(store, unregisterPusherResult = { _, _, _ -> Result.failure(Exception()) })
        provider.registerWith(FakeMatrixClient(), provider.getDistributors().single())
        assertThat(provider.unregister(FakeMatrixClient()).isFailure).isTrue()
        assertThat(store.activeTopics()).hasSize(1)
    }

    @Test
    fun `session deleted forgets the topic`() = runTest {
        val store = InMemoryGsecPushStore()
        val provider = provider(store)
        provider.registerWith(FakeMatrixClient(), provider.getDistributors().single())
        provider.onSessionDeleted(FakeMatrixClient().sessionId)
        assertThat(store.topic("cs")).isNull()
        assertThat(store.activeTopics()).isEmpty()
    }

    @Test
    fun `always one distributor, cannot rotate`() {
        val provider = provider(InMemoryGsecPushStore())
        assertThat(provider.getDistributors().map { it.value }).containsExactly("gsec-push")
        assertThat(provider.canRotateToken()).isFalse()
        assertThat(provider.name).isEqualTo("gsec push")
        assertThat(provider.index).isEqualTo(1)
    }
}
