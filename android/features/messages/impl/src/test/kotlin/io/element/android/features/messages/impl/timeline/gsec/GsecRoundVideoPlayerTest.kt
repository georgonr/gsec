/*
 * GSEC (R-2701): inline round video playback.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.messages.impl.timeline.gsec

import com.google.common.truth.Truth.assertThat
import io.element.android.features.messages.impl.timeline.model.event.aTimelineItemVideoContent
import io.element.android.libraries.matrix.api.media.MediaSource
import io.element.android.tests.testutils.test
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import org.junit.Test
import java.io.File

class GsecRoundVideoPlayerTest {
    @Test
    fun `tap transitions follow iOS GsecRoundVideoPlayback`() {
        assertThat(GsecRoundVideoPlayback.onTap(GsecRoundVideoPhase.IDLE, hasFile = false))
            .isEqualTo(GsecRoundVideoTransition(GsecRoundVideoPhase.LOADING, needsLoad = true))
        assertThat(GsecRoundVideoPlayback.onTap(GsecRoundVideoPhase.IDLE, hasFile = true))
            .isEqualTo(GsecRoundVideoTransition(GsecRoundVideoPhase.PLAYING, needsLoad = false))
        assertThat(GsecRoundVideoPlayback.onTap(GsecRoundVideoPhase.FAILED, hasFile = false))
            .isEqualTo(GsecRoundVideoTransition(GsecRoundVideoPhase.LOADING, needsLoad = true))
        assertThat(GsecRoundVideoPlayback.onTap(GsecRoundVideoPhase.LOADING, hasFile = false))
            .isEqualTo(GsecRoundVideoTransition(GsecRoundVideoPhase.LOADING, needsLoad = false))
        assertThat(GsecRoundVideoPlayback.onTap(GsecRoundVideoPhase.PLAYING, hasFile = true).phase).isEqualTo(GsecRoundVideoPhase.PAUSED)
        assertThat(GsecRoundVideoPlayback.onTap(GsecRoundVideoPhase.PAUSED, hasFile = true).phase).isEqualTo(GsecRoundVideoPhase.PLAYING)
    }

    @Test
    fun `progress and label`() {
        assertThat(GsecRoundVideoPlayback.progress(0, 0)).isEqualTo(0f)
        assertThat(GsecRoundVideoPlayback.progress(5_000, 10_000)).isEqualTo(0.5f)
        assertThat(GsecRoundVideoPlayback.progress(12_000, 10_000)).isEqualTo(1f)
        assertThat(GsecRoundVideoPlayback.label(GsecRoundVideoPhase.IDLE, 0, 65_000)).isEqualTo("1:05")
        assertThat(GsecRoundVideoPlayback.label(GsecRoundVideoPhase.PLAYING, 4_200, 10_000)).isEqualTo("0:06")
        assertThat(GsecRoundVideoPlayback.label(GsecRoundVideoPhase.PAUSED, 10_000, 10_000)).isEqualTo("0:00")
    }

    @Test
    fun `tap loads the file and plays, tap again pauses, end pauses, stop resets`() = runTest {
        val file = File("/tmp/round.mp4")
        val gate = CompletableDeferred<Unit>()
        var loads = 0
        val presenter = GsecRoundVideoPresenter(
            fileLoader = { _, _, _ ->
                loads++
                gate.await()
                Result.success(file)
            },
            coordinator = GsecRoundVideoCoordinator(),
            content = aTimelineItemVideoContent(mediaSource = MediaSource("mxc://server/a")),
        )
        presenter.test {
            val initial = awaitItem()
            assertThat(initial.phase).isEqualTo(GsecRoundVideoPhase.IDLE)
            initial.eventSink(GsecRoundVideoEvent.Tap)
            awaitPhase(GsecRoundVideoPhase.LOADING)
            gate.complete(Unit)
            val playing = expectMostRecentPlaying()
            assertThat(playing.file).isEqualTo(file)
            playing.eventSink(GsecRoundVideoEvent.Tap)
            awaitPhase(GsecRoundVideoPhase.PAUSED)
            playing.eventSink(GsecRoundVideoEvent.Tap)
            awaitPhase(GsecRoundVideoPhase.PLAYING)
            playing.eventSink(GsecRoundVideoEvent.Ended)
            awaitPhase(GsecRoundVideoPhase.PAUSED)
            playing.eventSink(GsecRoundVideoEvent.Stop)
            awaitPhase(GsecRoundVideoPhase.IDLE)
            // The file is kept: playing again needs no new download.
            playing.eventSink(GsecRoundVideoEvent.Tap)
            awaitPhase(GsecRoundVideoPhase.PLAYING)
            assertThat(loads).isEqualTo(1)
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a failed download shows the error and a tap retries`() = runTest {
        var attempts = 0
        val gates = listOf(CompletableDeferred<Unit>(), CompletableDeferred<Unit>())
        val presenter = GsecRoundVideoPresenter(
            fileLoader = { _, _, _ ->
                gates[attempts++].await()
                Result.failure(IllegalStateException())
            },
            coordinator = GsecRoundVideoCoordinator(),
            content = aTimelineItemVideoContent(mediaSource = MediaSource("mxc://server/a")),
        )
        presenter.test {
            awaitItem().eventSink(GsecRoundVideoEvent.Tap)
            awaitPhase(GsecRoundVideoPhase.LOADING)
            gates[0].complete(Unit)
            val failed = awaitPhase(GsecRoundVideoPhase.FAILED)
            failed.eventSink(GsecRoundVideoEvent.Tap)
            awaitPhase(GsecRoundVideoPhase.LOADING)
            gates[1].complete(Unit)
            awaitPhase(GsecRoundVideoPhase.FAILED)
            assertThat(attempts).isEqualTo(2)
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `starting another round video pauses this one`() = runTest {
        val coordinator = GsecRoundVideoCoordinator()
        val presenter = GsecRoundVideoPresenter(
            fileLoader = { _, _, _ -> Result.success(File("/tmp/a.mp4")) },
            coordinator = coordinator,
            content = aTimelineItemVideoContent(mediaSource = MediaSource("mxc://server/a")),
        )
        presenter.test {
            awaitItem().eventSink(GsecRoundVideoEvent.Tap)
            val playing = expectMostRecentPlaying()
            assertThat(coordinator.playing.value).isEqualTo("mxc://server/a")
            coordinator.playing.value = "mxc://server/b"
            awaitPhase(GsecRoundVideoPhase.PAUSED)
            playing.eventSink(GsecRoundVideoEvent.Tap)
            awaitPhase(GsecRoundVideoPhase.PLAYING)
            assertThat(coordinator.playing.value).isEqualTo("mxc://server/a")
            cancelAndIgnoreRemainingEvents()
        }
    }

    private suspend fun app.cash.turbine.TurbineTestContext<GsecRoundVideoState>.awaitPhase(phase: GsecRoundVideoPhase): GsecRoundVideoState {
        while (true) {
            val item = awaitItem()
            if (item.phase == phase) return item
        }
    }

    private suspend fun app.cash.turbine.TurbineTestContext<GsecRoundVideoState>.expectMostRecentPlaying(): GsecRoundVideoState {
        while (true) {
            val item = awaitItem()
            if (item.phase == GsecRoundVideoPhase.PLAYING && item.file != null) return item
        }
    }
}
