package com.lxmw.musicapp.audio

import okhttp3.Call
import okhttp3.Dispatcher
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

class ChunkedDownloadException(val code: String, message: String) : Exception(message)

/**
 * Chunked, parallel audio transfer modelled after OfflineTune's
 * DownloadService: split the file into 1 MiB ranges, fetch up to four of
 * them concurrently over OkHttp (HTTP/2-capable) and write each range at
 * its offset in a RandomAccessFile/FileChannel.
 *
 * A plain sequential Dart `http` GET (the previous implementation) is
 * HTTP/1.1-only and one connection per song, which is much slower.
 */
class ChunkedAudioDownloader {
    companion object {
        const val DEFAULT_CHUNK_SIZE_BYTES = 1024 * 1024
        const val DEFAULT_PARALLELISM = 4
        private const val BUFFER_SIZE = 256 * 1024
        private const val PROGRESS_INTERVAL_MS = 200L
    }

    private val dispatcher = Dispatcher().apply {
        maxRequests = 64
        // 3 songs * 4 chunk workers + probes can hit the same host.
        maxRequestsPerHost = 32
    }

    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .writeTimeout(30, TimeUnit.SECONDS)
        .dispatcher(dispatcher)
        .build()

    private val cancelledIds = ConcurrentHashMap.newKeySet<String>()
    private val activeCalls = ConcurrentHashMap<String, MutableSet<Call>>()

    fun cancel(id: String) {
        cancelledIds.add(id)
        activeCalls.remove(id)?.forEach { it.cancel() }
    }

    /**
     * Downloads [url] to [destinationPath] and returns the total byte count.
     *
     * Throws [ChunkedDownloadException] with code `CANCELLED` when cancelled,
     * `RANGE_UNSUPPORTED` when the server ignores Range requests (callers can
     * fall back to a plain single-stream download), or another code on failure.
     */
    fun download(
        id: String,
        url: String,
        destinationPath: String,
        chunkSize: Int = DEFAULT_CHUNK_SIZE_BYTES,
        parallelism: Int = DEFAULT_PARALLELISM,
        onProgress: (received: Long, total: Long) -> Unit = { _, _ -> },
    ): Long {
        cancelledIds.remove(id)
        val total = probeTotal(id, url)
            ?: throw ChunkedDownloadException(
                "RANGE_UNSUPPORTED",
                "Server does not report a size for ranged downloads",
            )
        if (total < 1024) {
            throw ChunkedDownloadException("TOO_SMALL", "Downloaded file was too small")
        }

        val effectiveChunk = if (chunkSize > 0) chunkSize else DEFAULT_CHUNK_SIZE_BYTES
        val effectiveParallelism = parallelism.coerceIn(1, 8)
        val chunkCount = ((total + effectiveChunk - 1) / effectiveChunk).toInt()
        val nextChunk = AtomicInteger(0)
        val received = AtomicLong(0)
        val lastProgressAt = AtomicLong(0)
        val failure = AtomicReference<Throwable?>(null)
        val workers = Executors.newFixedThreadPool(effectiveParallelism)
        val file = File(destinationPath)
        file.parentFile?.mkdirs()

        try {
            RandomAccessFile(file, "rw").use { raf ->
                raf.setLength(total)
                val channel = raf.channel

                val tasks = (0 until effectiveParallelism).map {
                    workers.submit {
                        try {
                            while (true) {
                                if (cancelledIds.contains(id)) {
                                    throw ChunkedDownloadException("CANCELLED", "Download cancelled")
                                }
                                if (failure.get() != null) return@submit
                                val index = nextChunk.getAndIncrement()
                                if (index >= chunkCount) return@submit
                                downloadChunk(
                                    id = id,
                                    url = url,
                                    channel = channel,
                                    index = index,
                                    chunkSize = effectiveChunk,
                                    total = total,
                                    received = received,
                                ) { count ->
                                    val now = System.currentTimeMillis()
                                    val last = lastProgressAt.get()
                                    if (now - last >= PROGRESS_INTERVAL_MS &&
                                        lastProgressAt.compareAndSet(last, now)
                                    ) {
                                        onProgress(count, total)
                                    }
                                }
                            }
                        } catch (t: Throwable) {
                            if (failure.compareAndSet(null, t)) {
                                // Stop the other chunk workers quickly.
                                activeCalls[id]?.forEach { it.cancel() }
                            }
                        }
                    }
                }
                tasks.forEach { it.get() }
            }

            // Still inside the try block: cancelledIds is cleared only in the
            // finally below, so a cancellation that raced with the workers is
            // reported as CANCELLED (not as a generic network error).
            if (cancelledIds.contains(id)) {
                throw ChunkedDownloadException("CANCELLED", "Download cancelled")
            }
            val failed = failure.get()
            if (failed != null) {
                if (failed is ChunkedDownloadException) throw failed
                throw ChunkedDownloadException(
                    "DOWNLOAD_FAILED",
                    failed.message ?: failed.toString(),
                )
            }
            val downloaded = received.get()
            if (downloaded != total) {
                throw ChunkedDownloadException(
                    "INCOMPLETE",
                    "Incomplete download ($downloaded of $total bytes)",
                )
            }
            onProgress(total, total)
            return total
        } finally {
            workers.shutdownNow()
            activeCalls.remove(id)
            cancelledIds.remove(id)
        }
    }

    private fun probeTotal(id: String, url: String): Long? {
        val request = Request.Builder()
            .url(url)
            .header("Range", "bytes=0-0")
            .header("Accept-Encoding", "identity")
            .build()
        val call = client.newCall(request)
        trackCall(id, call)
        try {
            call.execute().use { response ->
                if (response.code == 206) {
                    val contentRange = response.header("Content-Range")
                    val total = contentRange?.substringAfterLast('/')?.trim()?.toLongOrNull()
                    if (total != null && total > 0) return total
                }
                if (response.code != 200) {
                    throw ChunkedDownloadException(
                        "HTTP_${response.code}",
                        "Stream request failed with HTTP ${response.code}",
                    )
                }
                // 200 means the server ignored the Range request.
                return null
            }
        } finally {
            untrackCall(id, call)
        }
    }

    private fun downloadChunk(
        id: String,
        url: String,
        channel: java.nio.channels.FileChannel,
        index: Int,
        chunkSize: Int,
        total: Long,
        received: AtomicLong,
        onBytes: (Long) -> Unit,
    ) {
        val start = index.toLong() * chunkSize
        val end = minOf(start + chunkSize, total) - 1
        if (start > end) return
        val expected = end - start + 1

        val request = Request.Builder()
            .url(url)
            .header("Range", "bytes=$start-$end")
            .header("Accept-Encoding", "identity")
            .build()
        val call = client.newCall(request)
        trackCall(id, call)
        try {
            if (cancelledIds.contains(id)) {
                throw ChunkedDownloadException("CANCELLED", "Download cancelled")
            }
            call.execute().use { response ->
                if (response.code != 206) {
                    throw ChunkedDownloadException(
                        "HTTP_${response.code}",
                        "Chunk request failed with HTTP ${response.code}",
                    )
                }
                val body = response.body
                    ?: throw ChunkedDownloadException("EMPTY_RESPONSE", "Empty chunk response")
                body.byteStream().use { input ->
                    val buffer = ByteArray(BUFFER_SIZE)
                    var position = start
                    var written = 0L
                    while (true) {
                        if (cancelledIds.contains(id)) {
                            throw ChunkedDownloadException("CANCELLED", "Download cancelled")
                        }
                        val read = input.read(buffer)
                        if (read == -1) break
                        if (written + read > expected) {
                            throw ChunkedDownloadException(
                                "CHUNK_TOO_LONG",
                                "Chunk response was longer than requested",
                            )
                        }
                        channel.write(ByteBuffer.wrap(buffer, 0, read), position)
                        position += read
                        written += read
                        onBytes(received.addAndGet(read.toLong()))
                    }
                    if (written != expected) {
                        throw ChunkedDownloadException(
                            "CHUNK_INCOMPLETE",
                            "Chunk $index incomplete: $written of $expected bytes",
                        )
                    }
                }
            }
        } finally {
            untrackCall(id, call)
        }
    }

    private fun trackCall(id: String, call: Call) {
        activeCalls
            .computeIfAbsent(id) {
                Collections.synchronizedSet(ConcurrentHashMap.newKeySet())
            }
            .add(call)
    }

    private fun untrackCall(id: String, call: Call) {
        activeCalls[id]?.remove(call)
    }
}
