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

    // Las descargas son largas: sin plazo total por llamada, solo por inactividad.
    private val downloadHttp = http.newBuilder().callTimeout(0, java.util.concurrent.TimeUnit.SECONDS)
        .readTimeout(30, java.util.concurrent.TimeUnit.SECONDS).build()
    private val downloads: AsmrDownloads? = filesDir?.let { AsmrDownloads(it, downloadHttp, vision, MAX_HEIGHT) }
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
            // Vistas, fecha exacta y Me gusta de un vídeo.
            "details" -> {
                val id = call.argument<String>("id")
                if (id == null || !VIDEO_ID.matches(id)) {
                    result.error("BAD_ID", "Vídeo no válido", null)
                    return
                }
                run(result, "details") { details(id) }
            }
            // Visualizaciones de varias canciones o vídeos (para las filas de las listas).
            "viewCounts" -> {
                val ids = call.argument<List<String>>("ids")?.filter { VIDEO_ID.matches(it) }?.distinct()?.take(MAX_VIEW_IDS)
                if (ids.isNullOrEmpty()) {
                    result.success(emptyMap<String, Long>())
                    return
                }
                run(result, "viewCounts") { viewCounts(ids) }
            }
            // Descargas de vídeo guardadas en el teléfono.
            "download" -> {
                val id = call.argument<String>("id")
                val store = downloads
                if (id == null || !VIDEO_ID.matches(id) || store == null) {
                    result.error("BAD_ID", "Vídeo no válido", null)
                    return
                }
                val meta = mapOf(
                    "title" to call.argument<String>("title"),
                    "date" to call.argument<String>("date"),
                    "views" to call.argument<String>("views"),
                    "thumbnail" to call.argument<String>("thumbnail"),
                    "channel" to call.argument<String>("channel"),
                )
                store.start(id, meta, (call.argument<Number>("duration") ?: 0).toLong())
                result.success(null)
            }
            "downloadProgress" -> result.success(downloads?.progress() ?: emptyMap<String, Any>())
            "downloads" -> result.success(downloads?.list() ?: emptyList<Any>())
            "cancelDownload", "deleteDownload" -> {
                val id = call.argument<String>("id")
                if (id == null || !VIDEO_ID.matches(id)) {
                    result.error("BAD_ID", "Vídeo no válido", null)
                    return
                }
                if (call.method == "cancelDownload") downloads?.cancel(id) else downloads?.delete(id)
                result.success(null)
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
        // «47 K visualizaciones • hace 5 días»: las vistas son la primera parte, si hay dos.
        val views = if (parts != null && parts.length() >= 2) {
            parts.optJSONObject(0)?.optJSONObject("text")?.optString("content")?.replace(' ', ' ')
        } else {
            null
        }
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
        return item(id, title, thumbnail, seconds, date, views)
    }

    // Formato anterior (`videoRenderer`), por si YouTube lo devuelve.
    private fun fromVideoRenderer(video: JSONObject): Map<String, Any?>? = item(
        video.optString("videoId"),
        video.optJSONObject("title")?.optJSONArray("runs")?.optJSONObject(0)?.optString("text").orEmpty(),
        video.optJSONObject("thumbnail")?.optJSONArray("thumbnails")?.let(::lastHttps),
        clock(video.optJSONObject("lengthText")?.optString("simpleText").orEmpty()),
        video.optJSONObject("publishedTimeText")?.optString("simpleText"),
        video.optJSONObject("shortViewCountText")?.optString("simpleText")?.replace(' ', ' '),
    )

    private fun item(
        id: String,
        title: String,
        thumbnail: String?,
        seconds: Long,
        date: String?,
        views: String?,
    ): Map<String, Any?>? {
        // Sin duración son directos o estrenos: no hay vídeo que reproducir todavía.
        if (!VIDEO_ID.matches(id) || title.isEmpty() || seconds <= 0) return null
        return mapOf(
            "id" to id,
            "title" to title,
            "thumbnail" to thumbnail,
            "duration" to seconds,
            "date" to date?.takeIf { it.isNotEmpty() },
            "views" to views?.takeIf { it.isNotEmpty() },
        )
    }

    // Las visualizaciones cambian poco: se recuerdan para no repetir la petición al volver a una lista.
    private val viewCache = object : LinkedHashMap<String, Long>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Long>?) = size > 3000
    }
    private val statsPool: ExecutorService = Executors.newFixedThreadPool(3)

    /**
     * Visualizaciones de [ids] con una petición `player` del cliente VISIONOS por cada una (la misma
     * que resuelve el audio, ~0,1 s), de tres en tres. Las que fallan simplemente no salen.
     */
    private fun viewCounts(ids: List<String>): Map<String, Long> {
        val started = System.currentTimeMillis()
        val out = java.util.concurrent.ConcurrentHashMap<String, Long>()
        val pending = ArrayList<java.util.concurrent.Future<*>>()
        for (id in ids) {
            val known = synchronized(viewCache) { viewCache[id] }
            if (known != null) {
                out[id] = known
                continue
            }
            pending += statsPool.submit {
                try {
                    val count = vision.player(id).optJSONObject("videoDetails")?.optString("viewCount")?.toLongOrNull()
                    if (count != null) {
                        out[id] = count
                        synchronized(viewCache) { viewCache[id] = count }
                    }
                } catch (_: Exception) {
                    // Sin dato para esta: la fila se queda sin visualizaciones.
                }
            }
        }
        for (task in pending) runCatching { task.get(12, java.util.concurrent.TimeUnit.SECONDS) }
        Log.i(
            LOG_TAG,
            "asmr_views success=true asked=${ids.size} got=${out.size} durationMs=${System.currentTimeMillis() - started}",
        )
        return out
    }

    /** Vistas, fecha y Me gusta de un vídeo (petición `next` de la API web, en español). */
    private fun details(id: String): Map<String, Any?> {
        val json = browse("next", JSONObject().put("videoId", id))
        val contents = json.optJSONObject("contents")?.optJSONObject("twoColumnWatchNextResults")
            ?.optJSONObject("results")?.optJSONObject("results")?.optJSONArray("contents")
        var primary: JSONObject? = null
        if (contents != null) {
            for (i in 0 until contents.length()) {
                primary = contents.optJSONObject(i)?.optJSONObject("videoPrimaryInfoRenderer")
                if (primary != null) break
            }
        }
        val info = primary ?: error("sin datos del vídeo")
        val views = info.optJSONObject("viewCount")?.optJSONObject("videoViewCountRenderer")
            ?.optJSONObject("viewCount")?.optString("simpleText")?.replace(' ', ' ')
        val date = info.optJSONObject("dateText")?.optString("simpleText")
        val buttons = info.optJSONObject("videoActions")?.optJSONObject("menuRenderer")?.optJSONArray("topLevelButtons")
        val likes = buttons?.optJSONObject(0)?.optJSONObject("segmentedLikeDislikeButtonViewModel")
            ?.optJSONObject("likeButtonViewModel")?.optJSONObject("likeButtonViewModel")
            ?.optJSONObject("toggleButtonViewModel")?.optJSONObject("toggleButtonViewModel")
            ?.optJSONObject("defaultButtonViewModel")?.optJSONObject("buttonViewModel")
            ?.optString("title")?.replace(' ', ' ')
        return mapOf(
            "views" to views?.takeIf { it.isNotEmpty() },
            "date" to date?.takeIf { it.isNotEmpty() },
            "likes" to likes?.takeIf { it.isNotEmpty() },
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
     * y se sirve desde 127.0.0.1 (ExoPlayer los junta). Un vídeo descargado usa el mismo manifiesto
     * apuntando a sus archivos locales (también por 127.0.0.1), y suena sin internet. Sin nada de
     * eso, respaldo con NewPipe.
     */
    private fun stream(id: String): Map<String, Any?> {
        val started = System.currentTimeMillis()
        val token = id + "-" + java.lang.Long.toHexString(System.nanoTime())
        try {
            val local = downloads?.manifestFor(id, "http://127.0.0.1:${localPort()}/f/$fileKey")
            if (local != null) {
                serve(token, local)
                Log.i(LOG_TAG, "asmr_stream success=true mode=local durationMs=${System.currentTimeMillis() - started}")
                return mapOf(
                    "url" to "http://127.0.0.1:${localPort()}/$token.mpd",
                    "height" to 0,
                    "userAgent" to "",
                    "dash" to true,
                    "local" to true,
                )
            }
            val pick = AsmrFormats.pick(vision.player(id), MAX_HEIGHT)
            serve(token, AsmrFormats.manifest(pick.seconds, pick.video, pick.videoUrl, pick.audio, pick.audioUrl))
            Log.i(
                LOG_TAG,
                "asmr_stream success=true mode=dash height=${pick.video.height} " +
                    "durationMs=${System.currentTimeMillis() - started}",
            )
            return mapOf(
                "url" to "http://127.0.0.1:${localPort()}/$token.mpd",
                "height" to pick.video.height,
                "userAgent" to vision.userAgent,
                "dash" to true,
            )
        } catch (error: Exception) {
            Log.w(LOG_TAG, "asmr_stream dash=false reason=${error.javaClass.simpleName}: ${error.message}")
        }
        return progressive(id)
    }

    // ---- Servidor local (solo 127.0.0.1, solo lectura): manifiestos y archivos descargados ----

    private val manifests = object : LinkedHashMap<String, String>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?) = size > 8
    }
    private var server: ServerSocket? = null

    // Clave al azar en la ruta de los archivos: otra app del teléfono no puede adivinarla.
    private val fileKey = java.security.SecureRandom().let { random ->
        ByteArray(12).also(random::nextBytes).joinToString("") { "%02x".format(it) }
    }

    private fun serve(token: String, manifest: String) {
        synchronized(manifests) { manifests[token] = manifest }
    }

    private fun localPort(): Int = synchronized(lock) {
        server?.localPort ?: ServerSocket(0, 16, InetAddress.getByName("127.0.0.1")).also { socket ->
            server = socket
            Thread({
                while (!socket.isClosed) {
                    val client = try { socket.accept() } catch (_: Exception) { break }
                    Thread { answer(client) }.start()
                }
            }, "asmr-manifest").apply { isDaemon = true }.start()
        }.localPort
    }

    private fun answer(client: java.net.Socket) {
        try {
            client.use { socket ->
                socket.soTimeout = 10_000
                val input = socket.getInputStream().bufferedReader(Charsets.ISO_8859_1)
                val line = input.readLine().orEmpty()
                var range: String? = null
                while (true) {
                    val header = input.readLine() ?: break
                    if (header.isEmpty()) break
                    if (header.startsWith("Range:", ignoreCase = true)) range = header.substring(6).trim()
                }
                val out = socket.getOutputStream()
                val file = Regex("^GET /f/$fileKey/([A-Za-z0-9_-]{11})\\.([va]) ").find(line)
                if (file != null) {
                    serveFile(out, file.groupValues[1], file.groupValues[2], range)
                    return
                }
                val token = Regex("^GET /([A-Za-z0-9_-]+)\\.mpd ").find(line)?.groupValues?.get(1)
                val body = token?.let { synchronized(manifests) { manifests[it] } }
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
        } catch (_: java.io.IOException) {
            // El reproductor cerró la conexión (saltó a otra parte): nada que hacer.
        }
    }

    /** Un archivo guardado, con soporte de `Range` (ExoPlayer lo pide por tramos). */
    private fun serveFile(out: java.io.OutputStream, id: String, kind: String, range: String?) {
        val file = downloads?.file(id, kind)?.takeIf { it.exists() }
        if (file == null) {
            out.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
            out.flush()
            return
        }
        val length = file.length()
        var start = 0L
        var end = length - 1
        val match = range?.let { Regex("^bytes=(\\d*)-(\\d*)$").find(it) }
        if (match != null) {
            val from = match.groupValues[1]
            val to = match.groupValues[2]
            if (from.isEmpty() && to.isNotEmpty()) {
                // «últimos N bytes»
                start = maxOf(0L, length - to.toLong())
            } else if (from.isNotEmpty()) {
                start = from.toLong()
                if (to.isNotEmpty()) end = minOf(to.toLong(), length - 1)
            }
        }
        if (start > end || start >= length) {
            out.write(
                ("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */$length\r\nContent-Length: 0\r\n" +
                    "Connection: close\r\n\r\n").toByteArray(),
            )
            out.flush()
            return
        }
        val partial = match != null
        val type = if (kind == "v") "video/mp4" else "audio/mp4"
        val head = StringBuilder(if (partial) "HTTP/1.1 206 Partial Content\r\n" else "HTTP/1.1 200 OK\r\n")
            .append("Content-Type: $type\r\nAccept-Ranges: bytes\r\nContent-Length: ${end - start + 1}\r\n")
        if (partial) head.append("Content-Range: bytes $start-$end/$length\r\n")
        head.append("Connection: close\r\n\r\n")
        out.write(head.toString().toByteArray())
        java.io.RandomAccessFile(file, "r").use { source ->
            source.seek(start)
            val buffer = ByteArray(64 * 1024)
            var left = end - start + 1
            while (left > 0) {
                val n = source.read(buffer, 0, minOf(buffer.size.toLong(), left).toInt())
                if (n < 0) break
                out.write(buffer, 0, n)
                left -= n
            }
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
        statsPool.shutdownNow()
        runCatching { server?.close() }
    }

    private companion object {
        const val LOG_TAG = "MysicPlayback"
        const val MAX_HEIGHT = 720
        const val MAX_VIEW_IDS = 12
        // Los tokens de continuación de YouTube miden ~4,5 KB desde la segunda página.
        const val MAX_TOKEN = 16 * 1024
        const val VIDEOS_TAB = "EgZ2aWRlb3PyBgQKAjoA"
        val CODECS = Regex("codecs=\"([^\"]+)\"")
        val VIDEO_ID = Regex("^[A-Za-z0-9_-]{11}$")
        const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
    }
}
