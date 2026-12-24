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

        android.util.Log.d(
            "AudioResolver",
            "video=$videoId cap=$maxBitrateKbps streams=" +
                candidates.joinToString { s ->
                    "${s.id}:${s.format?.mimeType}:${s.averageBitrate}/${s.bitrate}"
                },
        )

        // NewPipe may report the bitrate only on `bitrate` (instant) or
        // `averageBitrate`; use whichever is known so caps work reliably.
        fun effectiveBitrate(stream: AudioStream): Int =
            if (stream.averageBitrate > 0) stream.averageBitrate else stream.bitrate

        // maxBitrateKbps == 0 means "highest available" (previous behavior):
        // prefer mp4, fall back to any audio format. With a cap, prefer mp4
        // within the cap; if YouTube only offers Opus/WebM below the cap
        // (common — mp4 audio is usually a single 128 kbps stream), prefer
        // the mp4 stream over the cap anyway: WebM/Opus files are not
        // playable as audio attachments in WhatsApp and other messengers,
        // and an m4a a few hundred KB larger is the safer default.
        val mp4Candidates = candidates.filter { it.format?.mimeType?.contains("mp4") == true }
        val chosen = if (maxBitrateKbps <= 0) {
            (mp4Candidates.ifEmpty { candidates }).maxByOrNull { stream -> effectiveBitrate(stream) }
        } else {
            val cap = maxBitrateKbps * 1000
            val mp4WithinCap = mp4Candidates.filter { effectiveBitrate(it) in 1..cap }
            if (mp4WithinCap.isNotEmpty()) {
                mp4WithinCap.maxByOrNull { effectiveBitrate(it) }
            } else {
                mp4Candidates.minByOrNull { stream ->
                    val bitrate = effectiveBitrate(stream)
                    if (bitrate > 0) bitrate else Int.MAX_VALUE
                } ?: candidates.minByOrNull { stream ->
                    val bitrate = effectiveBitrate(stream)
                    if (bitrate > 0) bitrate else Int.MAX_VALUE
                }
            }
        } ?: throw AudioResolverException("NO_AUDIO_STREAM", "No compatible audio stream found")

        android.util.Log.d(
            "AudioResolver",
            "chosen itag=${chosen.id} mime=${chosen.format?.mimeType} " +
                "avg=${chosen.averageBitrate} instant=${chosen.bitrate}",
        )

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
