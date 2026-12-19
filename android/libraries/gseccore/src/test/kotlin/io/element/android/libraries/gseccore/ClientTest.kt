/*
 * GSEC (LORA-PHASE2): the command layer against a scripted radio — framing of multi-frame answers, one request in
 * flight, timeouts, pushes on their own flow.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.libraries.gseccore

import com.google.common.truth.Truth.assertThat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ClientTest {
    private val pk = ByteArray(32) { (0xA0 + it).toByte() }
    private val other = ByteArray(32) { (0xB0 + it).toByte() }

    private fun hex(s: String) = Hex.decode(s.replace(" ", ""))

    /** A radio that answers like MyMesh.cpp; [queue] = messages waiting in its offline queue. */
    private inner class FakeRadio(val scope: CoroutineScope) {
        val written = mutableListOf<Int>()
        val queue = ArrayDeque<ByteArray>()
        var channels = 3
        var silent = false
        lateinit var client: GSecCoreClient

        fun reply(vararg frames: ByteArray) = frames.forEach { f -> scope.launch { client.onFrame(f) } }

        suspend fun write(frame: ByteArray): Boolean {
            val code = frame[0].toInt() and 0xFF
            written += code
            if (silent) return true
            when (code) {
                Cmd.APP_START -> reply(
                    hex("05 01 16 1e") + pk + ByteArray(12) + hex("f2 44 0d 00 24 f4 00 00 07 05") + "Node".toByteArray()
                )
                Cmd.DEVICE_QUERY -> reply(
                    hex("0d 0e 32") + byteArrayOf(channels.toByte()) + hex("01 02 03 04") + ByteArray(12) + ByteArray(40) +
                        "v1.19.0-gseccore.1".toByteArray().copyOf(20)
                )
                Cmd.SET_DEVICE_TIME -> reply(hex("00"))
                Cmd.GET_BATT_AND_STORAGE -> reply(hex("0c 68 10"))
                Cmd.GET_CONTACTS -> reply(
                    hex("02 01 00 00 00"),
                    hex("03") + other + hex("01 00 ff") + ByteArray(64) + "Jana".toByteArray().copyOf(32) + ByteArray(16),
                    hex("04 00 00 00 00"),
                )
                Cmd.GET_CHANNEL -> {
                    val i = frame[1].toInt()
                    if (i < channels) {
                        val name = if (i == 0) "Public" else ""
                        val secret = if (i == 0) GsecChannels.publicSecret else ByteArray(16)
                        reply(hex("12") + byteArrayOf(i.toByte()) + name.toByteArray().copyOf(32) + secret)
                    } else {
                        reply(hex("01 02"))
                    }
                }
                Cmd.SYNC_NEXT_MESSAGE -> reply(queue.removeFirstOrNull() ?: hex("0a"))
                Cmd.SEND_TXT_MSG -> reply(hex("06 00 78 56 34 12 10 27 00 00"))
                Cmd.GET_DEVICE_TIME -> reply(hex("09 10 00 00 00"))
                Cmd.GET_AUTOADD_CONFIG -> reply(hex("19 01"))
                Cmd.GET_CONTACT_BY_KEY -> reply(hex("01 02"))
                Cmd.SET_CHANNEL, Cmd.ADD_UPDATE_CONTACT, Cmd.SET_RADIO_PARAMS, Cmd.SEND_CHANNEL_TXT_MSG -> reply(hex("00"))
            }
            return true
        }
    }

    private fun TestScope.newClient(): Pair<GSecCoreClient, FakeRadio> {
        val radio = FakeRadio(this)
        val client = GSecCoreClient(write = radio::write)
        radio.client = client
        return client to radio
    }

    @Test
    fun `single answers are decoded`() = runTest {
        val (client, _) = newClient()
        assertThat(client.appStart()?.name).isEqualTo("Node")
        assertThat(client.deviceQuery()?.firmwareVersion).isEqualTo("v1.19.0-gseccore.1")
        assertThat(client.getDeviceTime()).isEqualTo(16)
        assertThat(client.getAutoaddConfig()).isEqualTo(1)
        assertThat(client.getBatteryMilliVolts()).isEqualTo(4200)
        assertThat(client.getChannel(0)?.name).isEqualTo("Public")
        assertThat(client.getChannel(5)).isNull()
        assertThat(client.getContactByKey(other)).isNull()
        assertThat(client.setDeviceTime(1)).isEqualTo(CmdResult.Ok)
    }

    @Test
    fun `GET_CONTACTS collects start, records and end`() = runTest {
        val (client, _) = newClient()
        val r = client.getContacts(0)!!
        assertThat(r.count).isEqualTo(1)
        assertThat(r.contacts.single().name).isEqualTo("Jana")
        assertThat(r.mostRecentLastMod).isEqualTo(0)
    }

    @Test
    fun `requests are serialized - one in flight at a time`() = runTest {
        val (client, radio) = newClient()
        val a = async { client.setChannel(1, "A", ByteArray(16) { 1 }) }
        val b = async { client.sendChannelText(1, "x", 1) }
        assertThat(a.await()).isEqualTo(CmdResult.Ok)
        assertThat(b.await()).isEqualTo(CmdResult.Ok)
        assertThat(radio.written).containsExactly(Cmd.SET_CHANNEL, Cmd.SEND_CHANNEL_TXT_MSG).inOrder()
    }

    @Test
    fun `no answer within 5 s is a timeout and the queue goes on`() = runTest {
        val (client, radio) = newClient()
        radio.silent = true
        val start = testScheduler.currentTime
        assertThat(client.appStart()).isNull()
        assertThat(testScheduler.currentTime - start).isEqualTo(5_000)
        assertThat(client.sendText(other, "x", 1, 0)).isEqualTo(SendResult.NoResponse)
        radio.silent = false
        assertThat(client.addUpdateContact(Commands.addUpdateContact(other, "Jana", 0))).isEqualTo(CmdResult.Ok)
    }

    @Test
    fun `sync next message returns messages then no more`() = runTest {
        val (client, radio) = newClient()
        radio.queue += hex("11 14 00 00 01 ff 00 05 00 00 00") + "Jana: ahoj".toByteArray()
        val m = client.syncNextMessage() as Frame.ChannelMessage
        assertThat(ChannelText.split(m.text)).isEqualTo(ChannelText.Parts("Jana", "ahoj"))
        assertThat(m.snr).isEqualTo(5f)
        assertThat(client.syncNextMessage()).isEqualTo(Frame.NoMoreMessages)
    }

    @Test
    fun `direct send returns the expected ack, pushes go to their own flow`() = runTest {
        val (client, _) = newClient()
        assertThat(client.sendText(other, "ahoj", 1, 2)).isEqualTo(SendResult.Sent(0x12345678, 10_000, false))
        val pushes = async { client.pushes.toListUntil(2) }
        runCurrent()
        client.onFrame(hex("82 78 56 34 12 e8 03 00 00"))
        client.onFrame(hex("83"))
        assertThat(pushes.await()).containsExactly(Frame.SendConfirmed(0x12345678, 1000), Frame.MsgWaiting).inOrder()
    }
}

private suspend fun <T> Flow<T>.toListUntil(n: Int): List<T> = take(n).toList()
