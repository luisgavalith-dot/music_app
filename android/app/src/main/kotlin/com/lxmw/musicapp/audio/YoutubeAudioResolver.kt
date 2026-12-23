package com.lxmw.musicapp.audio

import android.net.Uri
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.StreamInfo

class AudioResolverException(
    val code: String,
    message: String,
) : Exception(message)

data class ResolvedAudioStream(
    val url: String,
    val mimeType: String,
    val bitrate: Int,
    val itag: Int,
    val expiresAt: Long?,
    val audioLanguage: String?,
    val audioTrackName: String?,
)

/**
 * Resolves a YouTube video to a direct audio-only stream URL on this device.
 * The resulting URL is tied to this device's network and is intentionally not
 * cached beyond a single download attempt.
 */
class YoutubeAudioResolver {
    companion object {
        private val videoIdPattern = Regex("^[A-Za-z0-9_-]{11}$")
        private val initLock = Any()

        @Volatile
        private var initialized = false

        private fun ensureInitialized() {
            if (initialized) return
            synchronized(initLock) {
                if (!initialized) {
                    NewPipe.init(OkHttpDownloader())
                    initialized = true
                }
            }
        }
    }

    fun resolve(videoId: String, maxBitrateKbps: Int = 0): ResolvedAudioStream {
        if (!videoIdPattern.matches(videoId)) {
            throw AudioResolverException("INVALID_ARGUMENT", "Invalid YouTube video ID")
        }

        ensureInitialized()

        val service = ServiceList.YouTube
        val info = try {
            StreamInfo.getInfo(service, "https://www.youtube.com/watch?v=$videoId")
        } catch (e: Throwable) {
            throw AudioResolverException(
                "EXTRACTION_FAILED",
                e.message ?: "Could not extract audio stream",
            )
        }

        val candidates = info.audioStreams.filter { stream ->
            stream.isUrl &&
                stream.content.isNotBlank() &&
                (stream.format?.mimeType ?: "").startsWith("audio/")
        }
        if (candidates.isEmpty()) {
            throw AudioResolverException("NO_AUDIO_STREAM", "No compatible audio stream found")
        }

        val mp4Candidates = candidates.filter { it.format?.mimeType?.contains("mp4") == true }
        val pool = if (mp4Candidates.isNotEmpty()) mp4Candidates else candidates
        // maxBitrateKbps == 0 means "highest available" (previous behavior).
        // Otherwise pick the highest-quality stream that does not exceed the
        // cap; if every stream exceeds it, fall back to the smallest one so
        // low-quality downloads still work on videos with only high-bitrate
        // audio.
        val chosen = if (maxBitrateKbps <= 0) {
            pool.maxByOrNull { stream ->
                val bitrate = stream.averageBitrate
                if (bitrate > 0) bitrate else 0
            }
        } else {
            val cap = maxBitrateKbps * 1000
            val withinCap = pool.filter { it.averageBitrate in 1..cap }
            if (withinCap.isNotEmpty()) {
                withinCap.maxByOrNull { it.averageBitrate }
            } else {
                pool.minByOrNull { if (it.averageBitrate > 0) it.averageBitrate else Int.MAX_VALUE }
            }
        } ?: throw AudioResolverException("NO_AUDIO_STREAM", "No compatible audio stream found")

        val expiresAt = Uri.parse(chosen.content)
            .getQueryParameter("expire")
            ?.toLongOrNull()
            ?.times(1000L)

        return ResolvedAudioStream(
            url = chosen.content,
            mimeType = chosen.format?.mimeType ?: "audio/mp4",
            bitrate = if (chosen.averageBitrate > 0) chosen.averageBitrate else 0,
            itag = chosen.id.toIntOrNull() ?: 0,
            expiresAt = expiresAt,
            audioLanguage = chosen.audioLocale?.language,
            audioTrackName = chosen.audioTrackName,
        )
    }
}
