/*
 * GSEC (R-2612, L2-07): trimming a recorded voice message before it is sent. The Ogg/Opus recording is cut at Opus packet
 * boundaries (20 ms) without re-encoding (libraries/gsecl2b OggOpusTrimmer) into a new file; duration and waveform are
 * taken from the cut. The event format of the voice message does not change.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.messages.impl.voicemessages.composer

import io.element.android.libraries.gsecl2b.content.OggOpusTrimmer
import io.element.android.libraries.gsecl2b.content.GsecTrimRange
import io.element.android.libraries.voicerecorder.api.VoiceRecorderState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import timber.log.Timber
import java.io.File
import kotlin.time.Duration.Companion.milliseconds

internal data class GsecTrimmedVoice(val source: File, val finished: VoiceRecorderState.Finished)

internal suspend fun gsecTrimVoice(finished: VoiceRecorderState.Finished, startMs: Long, endMs: Long): GsecTrimmedVoice? = withContext(Dispatchers.IO) {
    runCatching {
        val range = GsecTrimRange(finished.duration.inWholeMilliseconds, startMs, endMs)
        if (range.isFullRange) return@runCatching null
        val result = OggOpusTrimmer.trim(finished.file.readBytes(), range.startMs, range.endMs)
        val output = File(finished.file.parentFile, finished.file.nameWithoutExtension + "-trim-${range.startMs}-${range.endMs}.ogg")
        output.writeBytes(result.data)
        GsecTrimmedVoice(
            source = finished.file,
            finished = VoiceRecorderState.Finished(
                file = output,
                mimeType = finished.mimeType,
                waveform = range.slice(finished.waveform),
                duration = result.durationMs.milliseconds,
            ),
        )
    }.onFailure { Timber.e(it, "GSEC: voice message not trimmed") }.getOrNull()
}
