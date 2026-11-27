package com.mysic.mysic

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import org.schabi.newpipe.extractor.localization.ContentCountry
import org.schabi.newpipe.extractor.localization.Localization
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URI
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Sección ASMR: lista los vídeos de un canal de YouTube y resuelve el vídeo de cada uno para
 * `video_player`. La lista se pide a la API web de YouTube (en español y por páginas, sin tope);
 * la reproducción usa el cliente VISIONOS (y NewPipe de respaldo).
 *
 * Canal `com.mysic/asmr`:
 *  - `channel` {url}: primera página {name, avatar, items: [{id, title, thumbnail, duration, date}], next}
 *  - `more` {token}: página siguiente {items, next}; `next` es null en la última
 *  - `stream` {id}: {url, height, userAgent, dash}
 */
internal class AsmrVideos(filesDir: java.io.File?) : MethodChannel.MethodCallHandler, AutoCloseable {
    private val http = OkHttpClient.Builder().callTimeout(8, java.util.concurrent.TimeUnit.SECONDS).build()
    private val vision = VisionOsClient(http, filesDir)
    private val executor: ExecutorService = Executors.newFixedThreadPool(3)
    private val main = Handler(Looper.getMainLooper())
    private val lock = Any()

    // El identificador del canal no cambia: se resuelve una vez por proceso.
    @Volatile
    private var channelId: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "channel" -> {
                val url = call.argument<String>("url")
                if (url == null || !isChannelUrl(url)) {
                    result.error("BAD_URL", "Canal no válido", null)
                    return
                }
                run(result, "channel") { channel(url) }
            }
            "more" -> {
                val token = call.argument<String>("token")
                if (token.isNullOrEmpty() || token.length > MAX_TOKEN) {
                    Log.w(LOG_TAG, "asmr_more success=false reason=BAD_TOKEN length=${token?.length}")
                    result.error("BAD_TOKEN", "Página no válida", null)
                    return
                }
                run(result, "more") { more(token) }
            }
            "stream" -> {
                val id = call.argument<String>("id")
                if (id == null || !VIDEO_ID.matches(id)) {
                    result.error("BAD_ID", "Vídeo no válido", null)
                    return
                }
                run(result, "stream") { stream(id) }
            }
            else -> result.notImplemented()
        }
    }

    private fun run(result: MethodChannel.Result, name: String, work: () -> Any?) {
        executor.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (error: Throwable) {
                Log.w(LOG_TAG, "asmr_$name success=false reason=${error.javaClass.simpleName}: ${error.message}")
                main.post { result.error("ASMR_FAILED", error.message ?: error.javaClass.simpleName, null) }
            }
        }
    }

    private fun ensureExtractor() {
        synchronized(lock) {
            if (NewPipe.getDownloader() == null) NewPipe.init(ExtractorDownloader())
            NewPipe.setupLocalization(Localization("es", "ES"), ContentCountry("ES"))
        }
    }

    // ---- Lista del canal (API web de YouTube, hl=es) ----

    private class Page(val items: List<Map<String, Any?>>, val next: String?)

    private fun channel(url: String): Map<String, Any?> {
        val started = System.currentTimeMillis()
        val id = channelId ?: resolveChannel(url).also { channelId = it }
        val json = browse("browse", JSONObject().put("browseId", id).put("params", VIDEOS_TAB))
        val rows = json.optJSONObject("contents")
            ?.optJSONObject("twoColumnBrowseResultsRenderer")?.optJSONArray("tabs")
            ?.let { tabs ->
                (0 until tabs.length()).asSequence()
                    .mapNotNull { tabs.optJSONObject(it)?.optJSONObject("tabRenderer") }
                    .firstOrNull { it.optBoolean("selected") }
                    ?.optJSONObject("content")?.optJSONObject("richGridRenderer")?.optJSONArray("contents")
            } ?: error("El canal no tiene pestaña de vídeos")
        val page = parse(rows)
        val meta = json.optJSONObject("metadata")?.optJSONObject("channelMetadataRenderer")
        val avatar = meta?.optJSONObject("avatar")?.optJSONArray("thumbnails")?.let(::lastHttps)
        Log.i(
            LOG_TAG,
            "asmr_channel success=true items=${page.items.size} more=${page.next != null} " +
                "durationMs=${System.currentTimeMillis() - started}",
        )
        return mapOf(
            "name" to meta?.optString("title"),
            "avatar" to avatar,
            "items" to page.items,
            "next" to page.next,
        )
    }

    private fun more(token: String): Map<String, Any?> {
        val started = System.currentTimeMillis()
        val json = browse("browse", JSONObject().put("continuation", token))
        val rows = json.optJSONArray("onResponseReceivedActions")?.optJSONObject(0)
            ?.optJSONObject("appendContinuationItemsAction")?.optJSONArray("continuationItems")
        val page = if (rows == null) Page(emptyList(), null) else parse(rows)
        Log.i(
            LOG_TAG,
            "asmr_more success=true items=${page.items.size} more=${page.next != null} " +
                "durationMs=${System.currentTimeMillis() - started}",
        )
        return mapOf("items" to page.items, "next" to page.next)
    }

    /** `https://www.youtube.com/@usuario` → `UC…`. */
    private fun resolveChannel(url: String): String {
        val json = browse("navigation/resolve_url", JSONObject().put("url", url))
        return json.optJSONObject("endpoint")?.optJSONObject("browseEndpoint")?.optString("browseId")
            ?.takeIf { it.startsWith("UC") } ?: error("No se encontró el canal")
    }

    private fun parse(rows: JSONArray): Page {
        val items = ArrayList<Map<String, Any?>>(rows.length())
        var token: String? = null
        for (i in 0 until rows.length()) {
            val row = rows.optJSONObject(i) ?: continue
            row.optJSONObject("continuationItemRenderer")?.let {
                token = it.optJSONObject("continuationEndpoint")?.optJSONObject("continuationCommand")
                    ?.optString("token")?.takeIf { value -> value.isNotEmpty() }
            }
            val content = row.optJSONObject("richItemRenderer")?.optJSONObject("content") ?: continue
            (content.optJSONObject("lockupViewModel")?.let(::fromLockup)
                ?: content.optJSONObject("videoRenderer")?.let(::fromVideoRenderer))
                ?.let(items::add)
        }
        return Page(items, token)
    }

    // Formato actual de YouTube (`lockupViewModel`).
    private fun fromLockup(lockup: JSONObject): Map<String, Any?>? {
        val id = lockup.optString("contentId")
        val meta = lockup.optJSONObject("metadata")?.optJSONObject("lockupMetadataViewModel")
        val title = meta?.optJSONObject("title")?.optString("content").orEmpty()
        val parts = meta?.optJSONObject("metadata")?.optJSONObject("contentMetadataViewModel")
            ?.optJSONArray("metadataRows")?.optJSONObject(0)?.optJSONArray("metadataParts")
        val date = parts?.optJSONObject(parts.length() - 1)?.optJSONObject("text")?.optString("content")
        val image = lockup.optJSONObject("contentImage")?.optJSONObject("thumbnailViewModel")
        val thumbnail = image?.optJSONObject("image")?.optJSONArray("sources")?.let(::lastHttps)
        var seconds = 0L
        val overlays = image?.optJSONArray("overlays")
        if (overlays != null) {
            for (i in 0 until overlays.length()) {
                val badges = overlays.optJSONObject(i)?.optJSONObject("thumbnailBottomOverlayViewModel")
                    ?.optJSONArray("badges") ?: continue
                for (j in 0 until badges.length()) {
                    val text = badges.optJSONObject(j)?.optJSONObject("thumbnailBadgeViewModel")?.optString("text")
                    if (!text.isNullOrEmpty()) seconds = maxOf(seconds, clock(text))
                }
            }
        }
        return item(id, title, thumbnail, seconds, date)
    }

    // Formato anterior (`videoRenderer`), por si YouTube lo devuelve.
    private fun fromVideoRenderer(video: JSONObject): Map<String, Any?>? = item(
        video.optString("videoId"),
        video.optJSONObject("title")?.optJSONArray("runs")?.optJSONObject(0)?.optString("text").orEmpty(),
        video.optJSONObject("thumbnail")?.optJSONArray("thumbnails")?.let(::lastHttps),
        clock(video.optJSONObject("lengthText")?.optString("simpleText").orEmpty()),
        video.optJSONObject("publishedTimeText")?.optString("simpleText"),
    )

    private fun item(id: String, title: String, thumbnail: String?, seconds: Long, date: String?): Map<String, Any?>? {
        // Sin duración son directos o estrenos: no hay vídeo que reproducir todavía.
        if (!VIDEO_ID.matches(id) || title.isEmpty() || seconds <= 0) return null
        return mapOf(
            "id" to id,
            "title" to title,
            "thumbnail" to thumbnail,
            "duration" to seconds,
            "date" to date?.takeIf { it.isNotEmpty() },
        )
    }

    /** «1:02:03» o «22:18» en segundos; 0 si no es una duración. */
    private fun clock(text: String): Long {
        val parts = text.trim().split(':')
        if (parts.size !in 2..3) return 0
        return parts.fold(0L) { total, part -> total * 60 + (part.toLongOrNull() ?: return 0) }
    }

    private fun lastHttps(images: JSONArray): String? {
        for (i in images.length() - 1 downTo 0) {
            val url = images.optJSONObject(i)?.optString("url").orEmpty()
            if (url.startsWith("https://")) return url
        }
        return null
    }

    private fun browse(path: String, body: JSONObject): JSONObject {
        body.put(
            "context",
            JSONObject().put(
                "client",
                JSONObject().put("clientName", "WEB").put("clientVersion", "2.20250101.00.00")
                    .put("hl", "es").put("gl", "ES"),
            ),
        )
        val request = okhttp3.Request.Builder()
            .url("https://www.youtube.com/youtubei/v1/$path?prettyPrint=false")
            .header("User-Agent", USER_AGENT)
            .post(body.toString().toRequestBody("application/json".toMediaType()))
            .build()
        return http.newCall(request).execute().use { response ->
            if (!response.isSuccessful) error("HTTP ${response.code}")
            JSONObject(response.body?.string().orEmpty())
        }
    }

    /**
     * YouTube ya no ofrece mp4 con imagen y sonido juntos: el vídeo y el audio van en archivos
     * separados. `video_player` solo abre una URL, así que se arma un manifiesto DASH con los dos
     * y se sirve desde 127.0.0.1 (ExoPlayer los junta). Sin eso, respaldo con NewPipe.
     */
    private fun stream(id: String): Map<String, Any?> {
        val started = System.currentTimeMillis()
        try {
            val response = vision.player(id)
            val dash = buildDash(response)
            val token = id + "-" + java.lang.Long.toHexString(System.nanoTime())
            serve(token, dash.manifest)
            Log.i(
                LOG_TAG,
                "asmr_stream success=true mode=dash height=${dash.height} durationMs=${System.currentTimeMillis() - started}",
            )
            return mapOf(
                "url" to "http://127.0.0.1:${localPort()}/$token.mpd",
                "height" to dash.height,
                "userAgent" to vision.userAgent,
                "dash" to true,
            )
        } catch (error: Exception) {
            Log.w(LOG_TAG, "asmr_stream dash=false reason=${error.javaClass.simpleName}: ${error.message}")
        }
        return progressive(id)
    }

    private class Dash(val manifest: String, val height: Int)

    private fun buildDash(response: JSONObject): Dash {
        val formats = response.optJSONObject("streamingData")?.optJSONArray("adaptiveFormats")
            ?: error("sin formatos")
        var video: JSONObject? = null
        var audio: JSONObject? = null
        for (i in 0 until formats.length()) {
            val f = formats.optJSONObject(i) ?: continue
            if (f.optString("url").isEmpty() || f.optJSONObject("initRange") == null || f.optJSONObject("indexRange") == null) continue
            val mime = f.optString("mimeType")
            if (mime.startsWith("video/mp4") && mime.contains("avc1")) {
                val height = f.optInt("height")
                if (height > MAX_HEIGHT) continue
                val best = video
                if (best == null || height > best.optInt("height") ||
                    (height == best.optInt("height") && f.optInt("fps") < best.optInt("fps"))
                ) {
                    video = f
                }
            } else if (mime.startsWith("audio/mp4")) {
                // Hay pistas de doblaje automático: se queda la original.
                val track = f.optJSONObject("audioTrack")
                if (track != null && !track.optBoolean("audioIsDefault", true)) continue
                val best = audio
                if (best == null || (f.optInt("itag") == 140 && best.optInt("itag") != 140) ||
                    (best.optInt("itag") != 140 && f.optLong("bitrate") > best.optLong("bitrate"))
                ) {
                    audio = f
                }
            }
        }
        val v = video ?: error("sin vídeo avc1")
        val a = audio ?: error("sin audio mp4")
        val seconds = response.optJSONObject("videoDetails")?.optString("lengthSeconds")?.toLongOrNull()
            ?: (v.optString("approxDurationMs").toLongOrNull()?.div(1000))
            ?: error("sin duración")
        fun range(f: JSONObject, name: String) =
            f.getJSONObject(name).let { "${it.getString("start")}-${it.getString("end")}" }
        fun codecs(f: JSONObject) = CODECS.find(f.optString("mimeType"))?.groupValues?.get(1) ?: ""
        fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
        val manifest = buildString {
            append("""<?xml version="1.0" encoding="UTF-8"?>""")
            append("""<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" minBufferTime="PT2S" """)
            append("""profiles="urn:mpeg:dash:profile:isoff-on-demand:2011" mediaPresentationDuration="PT${seconds}S"><Period>""")
            append("""<AdaptationSet id="0" mimeType="video/mp4" startWithSAP="1" subsegmentAlignment="true">""")
            append("""<Representation id="v" codecs="${esc(codecs(v))}" bandwidth="${v.optLong("bitrate")}" """)
            append("""width="${v.optInt("width")}" height="${v.optInt("height")}" frameRate="${v.optInt("fps", 30)}">""")
            append("<BaseURL>${esc(v.getString("url"))}</BaseURL>")
            append("""<SegmentBase indexRange="${range(v, "indexRange")}"><Initialization range="${range(v, "initRange")}"/></SegmentBase>""")
            append("</Representation></AdaptationSet>")
            append("""<AdaptationSet id="1" mimeType="audio/mp4" startWithSAP="1" subsegmentAlignment="true">""")
            append("""<Representation id="a" codecs="${esc(codecs(a))}" bandwidth="${a.optLong("bitrate")}" """)
            append("""audioSamplingRate="${a.optString("audioSampleRate", "44100")}">""")
            append("""<AudioChannelConfiguration schemeIdUri="urn:mpeg:dash:23003:3:audio_channel_configuration:2011" value="2"/>""")
            append("<BaseURL>${esc(a.getString("url"))}</BaseURL>")
            append("""<SegmentBase indexRange="${range(a, "indexRange")}"><Initialization range="${range(a, "initRange")}"/></SegmentBase>""")
            append("</Representation></AdaptationSet></Period></MPD>")
        }
        return Dash(manifest, v.optInt("height"))
    }

    // ---- Servidor local del manifiesto (solo 127.0.0.1, solo lectura) ----

    private val manifests = object : LinkedHashMap<String, String>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?) = size > 8
    }
    private var server: ServerSocket? = null

    private fun serve(token: String, manifest: String) {
        synchronized(manifests) { manifests[token] = manifest }
    }

    private fun localPort(): Int = synchronized(lock) {
        server?.localPort ?: ServerSocket(0, 8, InetAddress.getByName("127.0.0.1")).also { socket ->
            server = socket
            Thread({
                while (!socket.isClosed) {
                    val client = try { socket.accept() } catch (_: Exception) { break }
                    Thread { answer(client) }.start()
                }
            }, "asmr-manifest").apply { isDaemon = true }.start()
        }.localPort
    }

    private fun answer(client: java.net.Socket) = client.use { socket ->
        socket.soTimeout = 5_000
        val line = socket.getInputStream().bufferedReader().readLine().orEmpty()
        val token = Regex("^GET /([A-Za-z0-9_-]+)\\.mpd ").find(line)?.groupValues?.get(1)
        val body = token?.let { synchronized(manifests) { manifests[it] } }
        val out = socket.getOutputStream()
        if (body == null) {
            out.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
        } else {
            val bytes = body.toByteArray(Charsets.UTF_8)
            out.write(
                ("HTTP/1.1 200 OK\r\nContent-Type: application/dash+xml\r\nContent-Length: ${bytes.size}\r\n" +
                    "Connection: close\r\n\r\n").toByteArray(),
            )
            out.write(bytes)
        }
        out.flush()
    }

    private fun progressive(id: String): Map<String, Any?> {
        ensureExtractor()
        val started = System.currentTimeMillis()
        val info = StreamInfo.getInfo(ServiceList.YouTube, "https://www.youtube.com/watch?v=$id")
        // video_player no mezcla dos pistas: hace falta un mp4 con imagen y sonido a la vez.
        val muxed = info.videoStreams
            .asSequence()
            .filter { !it.isVideoOnly && it.isUrl }
            .filter { it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP }
            .filter { isAllowedMediaUrl(it.content) }
            .sortedByDescending { it.height.coerceAtMost(MAX_HEIGHT) }
            .firstOrNull()
            ?: error("Este vídeo no tiene un mp4 con sonido")
        Log.i(
            LOG_TAG,
            "asmr_stream success=true height=${muxed.height} durationMs=${System.currentTimeMillis() - started}",
        )
        return mapOf(
            "url" to muxed.content,
            "height" to muxed.height,
            "userAgent" to USER_AGENT,
        )
    }

    private fun isChannelUrl(value: String): Boolean = runCatching {
        val uri = URI(value)
        uri.scheme == "https" && (uri.host == "www.youtube.com" || uri.host == "youtube.com")
    }.getOrDefault(false)

    private fun isAllowedMediaUrl(value: String): Boolean = runCatching {
        val uri = URI(value)
        uri.scheme == "https" && uri.host != null && uri.host.endsWith(".googlevideo.com")
    }.getOrDefault(false)

    override fun close() {
        executor.shutdownNow()
        runCatching { server?.close() }
    }

    private companion object {
        const val LOG_TAG = "MysicPlayback"
        const val MAX_HEIGHT = 720
        // Los tokens de continuación de YouTube miden ~4,5 KB desde la segunda página.
        const val MAX_TOKEN = 16 * 1024
        const val VIDEOS_TAB = "EgZ2aWRlb3PyBgQKAjoA"
        val CODECS = Regex("codecs=\"([^\"]+)\"")
        val VIDEO_ID = Regex("^[A-Za-z0-9_-]{11}$")
        const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
    }
}
