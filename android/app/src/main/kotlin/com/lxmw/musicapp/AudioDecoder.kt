package com.lxmw.musicapp

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteOrder

/**
 * Decodes compressed audio (AAC in .mp4/.m4a, MP3, etc.) to raw s16le PCM using
 * the platform MediaCodec/MediaExtractor — no extra dependencies. Used by the
 * on-device Whisper transcription, which needs PCM samples but receives the
 * app's downloaded .mp4 files and cached .m4a streams.
 */
object AudioDecoder {

    /**
     * Decodes [inputPath] into raw little-endian s16le PCM written to [outputPath].
     * Returns a map with the decoded file's properties:
     * `path`, `sampleRate`, `channels`.
     *
     * @throws IllegalArgumentException when the file has no decodable audio track.
     * @throws IllegalStateException when the decoder fails mid-stream.
     */
    fun decodeToPcm(inputPath: String, outputPath: String): Map<String, Any> {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(inputPath)
            var trackIndex = -1
            var format: MediaFormat? = null
            var mime: String? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val m = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (m.startsWith("audio/")) {
                    trackIndex = i
                    format = f
                    mime = m
                    break
                }
            }
            if (trackIndex < 0 || format == null || mime == null) {
                throw IllegalArgumentException("No audio track in $inputPath")
            }
            extractor.selectTrack(trackIndex)
            val sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)

            val codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            val out = File(outputPath)
            val raf = RandomAccessFile(out, "rw")
            raf.setLength(0)
            try {
                val bufferInfo = MediaCodec.BufferInfo()
                var sawInputEos = false
                var sawOutputEos = false
                while (!sawOutputEos) {
                    if (!sawInputEos) {
                        val inIndex = codec.dequeueInputBuffer(10_000)
                        if (inIndex >= 0) {
                            val inputBuffer = codec.getInputBuffer(inIndex)!!
                            val sampleSize = extractor.readSampleData(inputBuffer, 0)
                            if (sampleSize < 0) {
                                codec.queueInputBuffer(
                                    inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                )
                                sawInputEos = true
                            } else {
                                codec.queueInputBuffer(
                                    inIndex, 0, sampleSize, extractor.sampleTime, 0,
                                )
                                extractor.advance()
                            }
                        }
                    }
                    when (val outIndex = codec.dequeueOutputBuffer(bufferInfo, 10_000)) {
                        MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            // Format is known upfront for AAC; nothing to do.
                        }
                        MediaCodec.INFO_TRY_AGAIN_LATER -> Unit
                        else -> if (outIndex >= 0) {
                            val pcm = codec.getOutputBuffer(outIndex)!!
                            val chunk = ByteArray(bufferInfo.size)
                            pcm.position(bufferInfo.offset)
                            pcm.get(chunk)
                            raf.write(chunk)
                            codec.releaseOutputBuffer(outIndex, false)
                            if (bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                                sawOutputEos = true
                            }
                        }
                    }
                }
                if (raf.length() == 0L) {
                    throw IllegalStateException("Decoder produced no PCM data for $inputPath")
                }
            } finally {
                codec.stop()
                codec.release()
                raf.close()
            }

            return mapOf(
                "path" to out.path,
                "sampleRate" to sampleRate,
                "channels" to channels,
            )
        } finally {
            extractor.release()
        }
    }
}
