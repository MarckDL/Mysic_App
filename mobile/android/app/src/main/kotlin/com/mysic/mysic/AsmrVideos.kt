package com.mysic.mysic

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.schabi.newpipe.extractor.Image
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.channel.ChannelInfo
import org.schabi.newpipe.extractor.channel.tabs.ChannelTabInfo
import org.schabi.newpipe.extractor.channel.tabs.ChannelTabs
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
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
 * Sección ASMR: lista los vídeos de un canal de YouTube y resuelve el mp4 de cada uno para
 * `video_player`. Usa el mismo extractor que el audio (NewPipe), sin servidor propio.
 *
 * Canal `com.mysic/asmr`:
 *  - `channel` {url, limit}: {name, avatar, items: [{id, title, thumbnail, duration, views, date}]}
 *  - `stream` {id}: {url, height, userAgent}
 */
internal class AsmrVideos(filesDir: java.io.File?) : MethodChannel.MethodCallHandler, AutoCloseable {
    private val http = OkHttpClient.Builder().callTimeout(8, java.util.concurrent.TimeUnit.SECONDS).build()
    private val vision = VisionOsClient(http, filesDir)
    private val executor: ExecutorService = Executors.newFixedThreadPool(3)
    private val main = Handler(Looper.getMainLooper())
    private val lock = Any()

    // El canal cambia poco: se guarda un rato para que volver a la sección sea inmediato.
    private var cachedChannel: Pair<Long, Map<String, Any?>>? = null
    private var cachedKey: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "channel" -> {
                val url = call.argument<String>("url")
                val limit = (call.argument<Int>("limit") ?: DEFAULT_LIMIT).coerceIn(1, MAX_LIMIT)
                if (url == null || !isChannelUrl(url)) {
                    result.error("BAD_URL", "Canal no válido", null)
                    return
                }
                run(result, "channel") { channel(url, limit) }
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
            // Títulos y fechas en español (por defecto salen en inglés). Se fija en cada petición: el
            // resolvedor de audio llama a `NewPipe.init`, que devuelve el idioma al de fábrica.
            NewPipe.setupLocalization(Localization("es", "ES"), ContentCountry("ES"))
        }
    }

    private fun channel(url: String, limit: Int): Map<String, Any?> {
        synchronized(lock) {
            val hit = cachedChannel
            if (hit != null && cachedKey == "$url|$limit" && System.currentTimeMillis() - hit.first < CHANNEL_TTL_MS) {
                return hit.second
            }
        }
        ensureExtractor()
        val started = System.currentTimeMillis()
        val service = ServiceList.YouTube
        val info = ChannelInfo.getInfo(service, url)
        val tab = info.tabs.firstOrNull { it.contentFilters.contains(ChannelTabs.VIDEOS) }
            ?: error("El canal no tiene pestaña de vídeos")
        val first = ChannelTabInfo.getInfo(service, tab)
        val items = ArrayList<Map<String, Any?>>()
        fun take(source: List<*>) {
            for (item in source) {
                if (items.size >= limit) return
                (item as? StreamInfoItem)?.let(::toMap)?.let(items::add)
            }
        }
        take(first.relatedItems)
        var page = first.nextPage
        while (items.size < limit && page != null) {
            val more = ChannelTabInfo.getMoreItems(service, tab, page)
            take(more.items)
            page = more.nextPage
        }
        // NewPipe entrega los títulos traducidos al inglés aunque se le pida español: se piden aparte
        // a YouTube con `hl=es` (título original o su traducción al español) y se sustituyen.
        val spanish = runCatching { spanishMeta(info.id, items.size) }
            .onFailure { Log.w(LOG_TAG, "asmr_spanish success=false reason=${it.javaClass.simpleName}") }
            .getOrDefault(emptyMap())
        val localized = items.map { item ->
            val meta = spanish[item["id"]]
            if (meta == null) item else item + mapOf("title" to meta.first, "date" to (meta.second ?: item["date"]))
        }
        val value = mapOf(
            "name" to info.name,
            "avatar" to largest(info.avatars),
            "items" to localized,
        )
        Log.i(
            LOG_TAG,
            "asmr_channel success=true items=${items.size} lang=${NewPipe.getPreferredLocalization().languageCode} " +
                "durationMs=${System.currentTimeMillis() - started}",
        )
        synchronized(lock) {
            cachedKey = "$url|$limit"
            cachedChannel = System.currentTimeMillis() to value
        }
        return value
    }

    /** id del vídeo → (título, fecha) en español, de la pestaña Vídeos del canal. */
    private fun spanishMeta(channelId: String, wanted: Int): Map<String, Pair<String, String?>> {
        val out = HashMap<String, Pair<String, String?>>()
        var json = browse(JSONObject().put("browseId", channelId).put("params", VIDEOS_TAB))
        var rows: JSONArray? = json.optJSONObject("contents")
            ?.optJSONObject("twoColumnBrowseResultsRenderer")?.optJSONArray("tabs")
            ?.let { tabs ->
                (0 until tabs.length()).asSequence()
                    .mapNotNull { tabs.optJSONObject(it)?.optJSONObject("tabRenderer") }
                    .firstOrNull { it.optBoolean("selected") }
                    ?.optJSONObject("content")?.optJSONObject("richGridRenderer")?.optJSONArray("contents")
            }
        var pages = 0
        while (rows != null && pages++ < 6) {
            var token: String? = null
            for (i in 0 until rows.length()) {
                val row = rows.optJSONObject(i) ?: continue
                row.optJSONObject("continuationItemRenderer")?.let {
                    token = it.optJSONObject("continuationEndpoint")?.optJSONObject("continuationCommand")?.optString("token")
                }
                val content = row.optJSONObject("richItemRenderer")?.optJSONObject("content") ?: continue
                content.optJSONObject("lockupViewModel")?.let { lockup ->
                    val id = lockup.optString("contentId")
                    val meta = lockup.optJSONObject("metadata")?.optJSONObject("lockupMetadataViewModel")
                    val title = meta?.optJSONObject("title")?.optString("content").orEmpty()
                    val parts = meta?.optJSONObject("metadata")?.optJSONObject("contentMetadataViewModel")
                        ?.optJSONArray("metadataRows")?.optJSONObject(0)?.optJSONArray("metadataParts")
                    val date = parts?.optJSONObject(parts.length() - 1)?.optJSONObject("text")?.optString("content")
                    if (id.isNotEmpty() && title.isNotEmpty()) out[id] = title to date?.takeIf { it.isNotEmpty() }
                }
                content.optJSONObject("videoRenderer")?.let { video ->
                    val id = video.optString("videoId")
                    val title = video.optJSONObject("title")?.optJSONArray("runs")?.optJSONObject(0)?.optString("text").orEmpty()
                    val date = video.optJSONObject("publishedTimeText")?.optString("simpleText")
                    if (id.isNotEmpty() && title.isNotEmpty()) out[id] = title to date?.takeIf { it.isNotEmpty() }
                }
            }
            val next = token
            if (out.size >= wanted || next.isNullOrEmpty()) break
            json = browse(JSONObject().put("continuation", next))
            rows = json.optJSONArray("onResponseReceivedActions")?.optJSONObject(0)
                ?.optJSONObject("appendContinuationItemsAction")?.optJSONArray("continuationItems")
        }
        return out
    }

    private fun browse(body: JSONObject): JSONObject {
        body.put(
            "context",
            JSONObject().put(
                "client",
                JSONObject().put("clientName", "WEB").put("clientVersion", "2.20250101.00.00")
                    .put("hl", "es").put("gl", "ES"),
            ),
        )
        val request = okhttp3.Request.Builder()
            .url("https://www.youtube.com/youtubei/v1/browse?prettyPrint=false")
            .header("User-Agent", USER_AGENT)
            .post(body.toString().toRequestBody("application/json".toMediaType()))
            .build()
        return http.newCall(request).execute().use { response ->
            if (!response.isSuccessful) error("HTTP ${response.code}")
            JSONObject(response.body?.string().orEmpty())
        }
    }

    private fun toMap(item: StreamInfoItem): Map<String, Any?>? {
        val id = VIDEO_ID_IN_URL.find(item.url)?.groupValues?.get(1) ?: return null
        // Directos y estrenos: no hay mp4 que reproducir.
        if (item.duration <= 0) return null
        return mapOf(
            "id" to id,
            "title" to item.name,
            "thumbnail" to largest(item.thumbnails),
            "duration" to item.duration,
            "views" to item.viewCount,
            "date" to item.textualUploadDate,
        )
    }

    private fun largest(images: List<Image>?): String? =
        images?.filter { it.url.startsWith("https://") }?.maxByOrNull { it.height }?.url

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
        const val DEFAULT_LIMIT = 48
        const val MAX_LIMIT = 200
        const val MAX_HEIGHT = 720
        const val CHANNEL_TTL_MS = 10 * 60 * 1000L
        const val VIDEOS_TAB = "EgZ2aWRlb3PyBgQKAjoA"
        val CODECS = Regex("codecs=\"([^\"]+)\"")
        val VIDEO_ID = Regex("^[A-Za-z0-9_-]{11}$")
        val VIDEO_ID_IN_URL = Regex("[?&]v=([A-Za-z0-9_-]{11})")
        const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
    }
}
