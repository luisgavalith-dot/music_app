package com.lxmw.musicapp

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import com.pichillilorenzo.flutter_inappwebview_android.InAppWebViewFlutterPlugin
import com.lxmw.musicapp.audio.AudioResolverException
import com.lxmw.musicapp.audio.ChunkedAudioDownloader
import com.lxmw.musicapp.audio.ChunkedDownloadException
import com.lxmw.musicapp.audio.YoutubeAudioResolver
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {

    private var youtubeChannel: MethodChannel? = null
    private val audioResolver = YoutubeAudioResolver()
    // Resolve up to 3 songs concurrently (OfflineTune resolves inside each
    // concurrent download task; a single-thread executor serialised them).
    private val audioResolverExecutor = Executors.newFixedThreadPool(3)
    private val chunkedAudioDownloader = ChunkedAudioDownloader()
    private val chunkedDownloadExecutor = Executors.newCachedThreadPool()

    companion object {
        @Volatile private var eventChannel: MethodChannel? = null

        fun forwardWebEvent(context: Context, json: String) {
            val ch = eventChannel ?: return
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                ch.invokeMethod("onEvent", json)
            }
        }

        fun setEventChannel(ch: MethodChannel?) { eventChannel = ch }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(InAppWebViewFlutterPlugin())

        // === Battery ===
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lxmw.musicapp/battery")
            .setMethodCallHandler { call, result ->
                if (call.method == "requestIgnoreBatteryOptimizations") {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(POWER_SERVICE) as PowerManager
                        if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                            startActivity(Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                data = Uri.parse("package:$packageName")
                            })
                        }
                    }
                    result.success(null)
                } else result.notImplemented()
            }

        // === Audio decode (for on-device Whisper transcription) ===
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lxmw.musicapp/audio_decoder")
            .setMethodCallHandler { call, result ->
                if (call.method == "decodeToPcm") {
                    val input = call.argument<String>("input")
                    val output = call.argument<String>("output")
                    if (input.isNullOrBlank() || output.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENT", "input and output are required", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val info = AudioDecoder.decodeToPcm(input, output)
                            runOnUiThread { result.success(info) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("DECODE_FAILED", e.message ?: "Decode failed", null)
                            }
                        }
                    }.start()
                } else result.notImplemented()
            }

        // === Install APK ===
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lxmw.musicapp/install")
            .setMethodCallHandler { call, result ->
                if (call.method == "installApk") {
                    val path = call.argument<String>("path")
                    if (path != null) {
                        val uri = FileProvider.getUriForFile(this, "${applicationContext.packageName}.fileprovider", File(path))
                        startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        result.success(null)
                    } else result.error("INVALID_PATH", "APK path is null", null)
                } else result.notImplemented()
            }

        // === YouTube Surface (playback control) ===
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lxmw.musicapp/youtube_surface")
        youtubeChannel = ch
        setEventChannel(ch)

        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureReady" -> {
                    startWebViewService()
                    result.success(null)
                }
                "moveToOverlay" -> {
                    WebViewPlayerService.instance?.ensureOverlayWindow()
                    result.success(null)
                }
                "cmd" -> {
                    val command = call.argument<String>("command") ?: ""
                    val args = call.arguments as Map<*, *>
                    val svc = WebViewPlayerService.instance
                    if (svc != null) {
                        svc.sendCommand(buildJs(command, args))
                        when (command) {
                            "load", "play" -> {
                                // resumeTimers re-enables JS setInterval paused by Android
                                svc.webView?.resumeTimers()
                                svc.acquireWakeLock()
                            }
                            "stop" -> svc.releaseWakeLock()
                        }
                    }
                    result.success(null)
                }
                "hasOverlayPermission" -> result.success(hasOverlayPermission())
                "requestOverlayPermission" -> {
                    requestOverlayPermission()
                    result.success(null)
                }
                "releaseWakeLock" -> {
                    WebViewPlayerService.instance?.releaseWakeLock()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // === On-device YouTube audio resolver ===
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lxmw.musicapp/audio_resolver")
            .setMethodCallHandler { call, result ->
                if (call.method != "resolveAudioStream") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val videoId = call.argument<String>("videoId")
                if (videoId.isNullOrBlank()) {
                    result.error("INVALID_ARGUMENT", "videoId is required", null)
                    return@setMethodCallHandler
                }
                val maxBitrateKbps = call.argument<Int>("maxBitrateKbps") ?: 0

                audioResolverExecutor.execute {
                    try {
                        val stream = audioResolver.resolve(videoId, maxBitrateKbps)
                        runOnUiThread {
                            result.success(mapOf(
                                "url" to stream.url,
                                "mimeType" to stream.mimeType,
                                "bitrate" to stream.bitrate,
                                "itag" to stream.itag,
                                "expiresAt" to stream.expiresAt,
                                "audioLanguage" to stream.audioLanguage,
                                "audioTrackName" to stream.audioTrackName,
                            ))
                        }
                    } catch (e: AudioResolverException) {
                        runOnUiThread { result.error(e.code, e.message, null) }
                    } catch (e: Throwable) {
                        runOnUiThread {
                            result.error(
                                "EXTRACTION_FAILED",
                                e.message ?: "Could not resolve audio stream",
                                null,
                            )
                        }
                    }
                }
            }

        // === Share song file as a plain document ===
        // share_plus's FileProvider reports the MIME from the file extension
        // (.m4a -> audio/mp4) and WhatsApp trusts that over the intent type,
        // so songs arrived as audio notes. We build the ACTION_SEND intent
        // ourselves through ShareDocumentProvider, which always reports
        // application/octet-stream.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lxmw.musicapp/share")
            .setMethodCallHandler { call, result ->
                if (call.method == "shareFile") {
                    val path = call.argument<String>("path")
                    val text = call.argument<String>("text")
                    if (path == null) {
                        result.error("INVALID_ARGUMENT", "path is required", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (!file.exists()) {
                        result.error("NOT_FOUND", "File not found: $path", null)
                        return@setMethodCallHandler
                    }
                    val uri = FileProvider.getUriForFile(
                        this,
                        "${applicationContext.packageName}.sharedocprovider",
                        file,
                    )
                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        if (!text.isNullOrBlank()) putExtra(Intent.EXTRA_TEXT, text)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    val chooser = Intent.createChooser(sendIntent, null).apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(chooser)
                    result.success(null)
                } else result.notImplemented()
            }

        // === On-device chunked audio downloader ===
        // Keeps transfers fast: 1 MiB byte ranges fetched in parallel over
        // OkHttp (HTTP/2) and written at their offsets via FileChannel.
        val downloadChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.lxmw.musicapp/audio_download",
        )
        downloadChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "downloadAudio" -> {
                    val id = call.argument<String>("id")
                    val url = call.argument<String>("url")
                    val path = call.argument<String>("path")
                    if (id.isNullOrBlank() || url.isNullOrBlank() || path.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENT", "id, url and path are required", null)
                        return@setMethodCallHandler
                    }
                    chunkedDownloadExecutor.execute {
                        try {
                            val total = chunkedAudioDownloader.download(
                                id = id,
                                url = url,
                                destinationPath = path,
                                onProgress = { received, totalBytes ->
                                    runOnUiThread {
                                        downloadChannel.invokeMethod(
                                            "downloadProgress",
                                            mapOf(
                                                "id" to id,
                                                "received" to received,
                                                "total" to totalBytes,
                                            ),
                                        )
                                    }
                                },
                            )
                            runOnUiThread { result.success(total) }
                        } catch (e: ChunkedDownloadException) {
                            runOnUiThread { result.error(e.code, e.message, null) }
                        } catch (e: Throwable) {
                            runOnUiThread {
                                result.error(
                                    "DOWNLOAD_FAILED",
                                    e.message ?: "Download failed",
                                    null,
                                )
                            }
                        }
                    }
                }
                "cancelAudioDownload" -> {
                    val id = call.argument<String>("id")
                    if (!id.isNullOrBlank()) chunkedAudioDownloader.cancel(id)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    // ── Service ───────────────────────────────────────────────────────────

    private fun startWebViewService() {
        val intent = Intent(this, WebViewPlayerService::class.java).apply {
            action = WebViewPlayerService.ACTION_START
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent)
        else startService(intent)
        android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
            WebViewPlayerService.instance?.ensureOverlayWindow()
        }, 500)
    }

    // ── JS builder ────────────────────────────────────────────────────────

    private fun buildJs(command: String, args: Map<*, *>): String {
        val jsArgs = when (command) {
            "load" -> {
                val videoId = args["videoId"] as? String ?: ""
                val startMs = (args["startMs"] as? Number)?.toLong() ?: 0L
                "\"$videoId\", ${startMs / 1000.0}"
            }
            "crossfade" -> {
                val videoId = args["videoId"] as? String ?: ""
                val startMs = (args["startMs"] as? Number)?.toLong() ?: 0L
                "\"$videoId\", ${startMs / 1000.0}"
            }
            "seek" -> "${(args["positionMs"] as? Number)?.toLong()?.div(1000.0) ?: 0.0}"
            "setVolume" -> "${((args["volume"] as? Number)?.toDouble()?.times(100))?.toInt() ?: 100}"
            "play", "pause", "stop" -> ""
            else -> args.filterKeys { it != "command" }.values.joinToString(", ") { v ->
                when (v) {
                    is String -> "\"${v.replace("\\", "\\\\").replace("\"", "\\\"")}\""
                    is Number, is Boolean -> v.toString()
                    else -> "null"
                }
            }
        }
        return "window.__cmd(\"$command\"${if (jsArgs.isNotEmpty()) ", $jsArgs" else ""})"
    }

    // ── Overlay permission ────────────────────────────────────────────────

    private fun hasOverlayPermission() =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) Settings.canDrawOverlays(this) else true

    private fun requestOverlayPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION).apply {
                data = Uri.parse("package:$packageName")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            })
        }
    }

    // ── Lifecycle ─────────────────────────────────────────────────────────

    override fun onResume() {
        super.onResume()
        setEventChannel(youtubeChannel)
        WebViewPlayerService.instance?.webView?.resumeTimers()
    }

    override fun onPause() {
        super.onPause()
        // WebView lives in WebViewPlayerService — do not pause it here
    }

    override fun onDestroy() {
        setEventChannel(null)
        audioResolverExecutor.shutdownNow()
        chunkedDownloadExecutor.shutdownNow()
        super.onDestroy()
    }
}
