/*
 * GSEC (R-2701): a round video message plays inline in its timeline bubble — port of iOS GsecContent
 * RoundVideo/GsecRoundVideoViews.swift (GsecRoundVideoPlayback). Tap plays it with sound, tap again pauses, a ring
 * shows the progress; at the end it rewinds and pauses. Only one round video of a room plays at a time. The decrypted
 * file is kept in the app cache (like voice messages), indexed by its mxc URI.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.messages.impl.timeline.gsec

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedFactory
import dev.zacsweers.metro.AssistedInject
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.Binds
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.IntoMap
import dev.zacsweers.metro.SingleIn
import io.element.android.features.messages.impl.timeline.di.TimelineItemEventContentKey
import io.element.android.features.messages.impl.timeline.di.TimelineItemPresenterFactory
import io.element.android.features.messages.impl.timeline.model.event.TimelineItemVideoContent
import io.element.android.libraries.architecture.Presenter
import io.element.android.libraries.di.CacheDirectory
import io.element.android.libraries.di.RoomScope
import io.element.android.libraries.matrix.api.media.MatrixMediaLoader
import io.element.android.libraries.matrix.api.media.MediaSource
import io.element.android.libraries.matrix.api.mxc.MxcTools
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import java.io.File

enum class GsecRoundVideoPhase { IDLE, LOADING, PLAYING, PAUSED, FAILED }

/** What a tap does (pure, see [GsecRoundVideoPlayback.onTap]). */
data class GsecRoundVideoTransition(val phase: GsecRoundVideoPhase, val needsLoad: Boolean)

object GsecRoundVideoPlayback {
    /** iOS GsecRoundVideoPlayback.toggle: idle/failed → load, loading → nothing, playing ⇄ paused. */
    fun onTap(phase: GsecRoundVideoPhase, hasFile: Boolean): GsecRoundVideoTransition = when (phase) {
        GsecRoundVideoPhase.IDLE, GsecRoundVideoPhase.FAILED ->
            if (hasFile) GsecRoundVideoTransition(GsecRoundVideoPhase.PLAYING, false) else GsecRoundVideoTransition(GsecRoundVideoPhase.LOADING, true)
        GsecRoundVideoPhase.LOADING -> GsecRoundVideoTransition(GsecRoundVideoPhase.LOADING, false)
        GsecRoundVideoPhase.PLAYING -> GsecRoundVideoTransition(GsecRoundVideoPhase.PAUSED, false)
        GsecRoundVideoPhase.PAUSED -> GsecRoundVideoTransition(GsecRoundVideoPhase.PLAYING, false)
    }

    /** Ring progress 0…1 (0 when the duration is unknown). */
    fun progress(positionMs: Long, durationMs: Long): Float =
        if (durationMs <= 0) 0f else (positionMs.toFloat() / durationMs).coerceIn(0f, 1f)

    /** "m:ss" of the remaining time while playing / paused, of the whole video otherwise. */
    fun label(phase: GsecRoundVideoPhase, positionMs: Long, durationMs: Long): String {
        val ms = when (phase) {
            GsecRoundVideoPhase.PLAYING, GsecRoundVideoPhase.PAUSED -> maxOf(0, durationMs - positionMs)
            else -> durationMs
        }
        val seconds = ((ms + 999) / 1000).toInt()
        return "%d:%02d".format(seconds / 60, seconds % 60)
    }
}

sealed interface GsecRoundVideoEvent {
    data object Tap : GsecRoundVideoEvent

    /** Played to the end (the player rewinds). */
    data object Ended : GsecRoundVideoEvent

    /** The bubble left the screen: the player is released. */
    data object Stop : GsecRoundVideoEvent
}

data class GsecRoundVideoState(
    val phase: GsecRoundVideoPhase,
    /** The decrypted video, once loaded. */
    val file: File?,
    val eventSink: (GsecRoundVideoEvent) -> Unit,
) {
    val isPlaying: Boolean get() = phase == GsecRoundVideoPhase.PLAYING
}

fun aGsecRoundVideoState(phase: GsecRoundVideoPhase = GsecRoundVideoPhase.IDLE) = GsecRoundVideoState(phase = phase, file = null, eventSink = {})

/** Which round video of the room plays (by its mxc URL); starting one pauses the others. */
@SingleIn(RoomScope::class)
@Inject
class GsecRoundVideoCoordinator {
    val playing = MutableStateFlow<String?>(null)
}

/** Fetches the decrypted video file. */
fun interface GsecRoundVideoFileLoader {
    suspend fun load(source: MediaSource, mimeType: String?, filename: String?): Result<File>
}

@ContributesBinding(RoomScope::class)
class DefaultGsecRoundVideoFileLoader(
    @CacheDirectory private val cacheDir: File,
    private val mxcTools: MxcTools,
    private val mediaLoader: MatrixMediaLoader,
) : GsecRoundVideoFileLoader {
    override suspend fun load(source: MediaSource, mimeType: String?, filename: String?): Result<File> {
        val cached = mxcTools.mxcUri2FilePath(source.safeUrl)?.let { File(File(cacheDir, CACHE_SUBDIR), it) }
            ?: return Result.failure(IllegalStateException("Invalid mxc URI"))
        if (cached.exists()) return Result.success(cached)
        return mediaLoader.downloadMediaFile(source = source, mimeType = mimeType, filename = filename).mapCatching { mediaFile ->
            mediaFile.use {
                cached.parentFile?.mkdirs()
                check(it.persist(cached.path)) { "Failed to move file to cache" }
                cached
            }
        }
    }

    private companion object {
        /** Under temp/, which the app clears like the voice message cache. */
        const val CACHE_SUBDIR = "temp/gsec-round-video"
    }
}

@AssistedInject
class GsecRoundVideoPresenter(
    private val fileLoader: GsecRoundVideoFileLoader,
    private val coordinator: GsecRoundVideoCoordinator,
    @Assisted private val content: TimelineItemVideoContent,
) : Presenter<GsecRoundVideoState> {
    @AssistedFactory
    fun interface Factory : TimelineItemPresenterFactory<TimelineItemVideoContent, GsecRoundVideoState> {
        override fun create(content: TimelineItemVideoContent): GsecRoundVideoPresenter
    }

    private val key = content.mediaSource.safeUrl
    private val phase = MutableStateFlow(GsecRoundVideoPhase.IDLE)
    private val file = MutableStateFlow<File?>(null)

    @Composable
    override fun present(): GsecRoundVideoState {
        val scope = rememberCoroutineScope()
        val phase by phase.collectAsState()
        val file by file.collectAsState()
        val playing by coordinator.playing.collectAsState()
        LaunchedEffect(playing) {
            // Another round video started: this one pauses.
            if (playing != key && this@GsecRoundVideoPresenter.phase.value == GsecRoundVideoPhase.PLAYING) {
                this@GsecRoundVideoPresenter.phase.value = GsecRoundVideoPhase.PAUSED
            }
        }

        fun handle(event: GsecRoundVideoEvent) {
            when (event) {
                GsecRoundVideoEvent.Tap -> {
                    val transition = GsecRoundVideoPlayback.onTap(this.phase.value, this.file.value != null)
                    this.phase.value = transition.phase
                    if (transition.phase == GsecRoundVideoPhase.PLAYING) coordinator.playing.value = key
                    if (transition.needsLoad) {
                        scope.launch {
                            fileLoader.load(content.mediaSource, content.mimeType, content.filename)
                                .onSuccess {
                                    this@GsecRoundVideoPresenter.file.value = it
                                    if (this@GsecRoundVideoPresenter.phase.value == GsecRoundVideoPhase.LOADING) {
                                        this@GsecRoundVideoPresenter.phase.value = GsecRoundVideoPhase.PLAYING
                                        coordinator.playing.value = key
                                    }
                                }
                                .onFailure { this@GsecRoundVideoPresenter.phase.value = GsecRoundVideoPhase.FAILED }
                        }
                    }
                }
                GsecRoundVideoEvent.Ended -> this.phase.value = GsecRoundVideoPhase.PAUSED
                GsecRoundVideoEvent.Stop -> {
                    if (this.phase.value != GsecRoundVideoPhase.FAILED) this.phase.value = GsecRoundVideoPhase.IDLE
                    coordinator.playing.compareAndSet(key, null)
                }
            }
        }

        return GsecRoundVideoState(phase = phase, file = file, eventSink = ::handle)
    }
}

@BindingContainer
@ContributesTo(RoomScope::class)
interface GsecRoundVideoPresenterBindingContainer {
    @Binds
    @IntoMap
    @TimelineItemEventContentKey(TimelineItemVideoContent::class)
    fun bindGsecRoundVideoPresenterFactory(factory: GsecRoundVideoPresenter.Factory): TimelineItemPresenterFactory<*, *>
}
