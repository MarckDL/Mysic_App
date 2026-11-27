package com.mysic.mysic

import android.util.Log
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/** Un archivo de vídeo o de audio de YouTube, con lo que hace falta para armar su manifiesto DASH. */
internal class AsmrFormat(
    val codecs: String,
    val bitrate: Long,
    val width: Int,
    val height: Int,
    val fps: Int,
    val rate: String,
    val initRange: String,
    val indexRange: String,
    val bytes: Long,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("codecs", codecs).put("bitrate", bitrate).put("width", width).put("height", height)
        .put("fps", fps).put("rate", rate).put("init", initRange).put("index", indexRange).put("bytes", bytes)

    companion object {
        private val CODECS = Regex("codecs=\"([^\"]+)\"")

        fun fromYoutube(f: JSONObject): AsmrFormat {
            fun range(name: String) = f.getJSONObject(name).let { "${it.getString("start")}-${it.getString("end")}" }
            return AsmrFormat(
                codecs = CODECS.find(f.optString("mimeType"))?.groupValues?.get(1) ?: "",
                bitrate = f.optLong("bitrate"),
                width = f.optInt("width"),
                height = f.optInt("height"),
                fps = f.optInt("fps", 30),
                rate = f.optString("audioSampleRate", "44100"),
                initRange = range("initRange"),
                indexRange = range("indexRange"),
                bytes = f.optString("contentLength").toLongOrNull() ?: 0L,
            )
        }

        fun fromJson(j: JSONObject) = AsmrFormat(
            j.getString("codecs"), j.getLong("bitrate"), j.getInt("width"), j.getInt("height"), j.getInt("fps"),
            j.getString("rate"), j.getString("init"), j.getString("index"), j.getLong("bytes"),
        )
    }
}

/** Los dos formatos elegidos de una respuesta `player` y su URL. */
internal class AsmrPick(
    val video: AsmrFormat,
    val videoUrl: String,
    val audio: AsmrFormat,
    val audioUrl: String,
    val seconds: Long,
)

internal object AsmrFormats {
    /** Vídeo avc1 en mp4 de hasta [maxHeight] y el audio original en m4a. */
    fun pick(response: JSONObject, maxHeight: Int): AsmrPick {
        val formats = response.optJSONObject("streamingData")?.optJSONArray("adaptiveFormats") ?: error("sin formatos")
        var video: JSONObject? = null
        var audio: JSONObject? = null
        for (i in 0 until formats.length()) {
            val f = formats.optJSONObject(i) ?: continue
            if (f.optString("url").isEmpty() || f.optJSONObject("initRange") == null || f.optJSONObject("indexRange") == null) continue
            val mime = f.optString("mimeType")
            if (mime.startsWith("video/mp4") && mime.contains("avc1")) {
                val height = f.optInt("height")
                if (height > maxHeight) continue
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
        return AsmrPick(AsmrFormat.fromYoutube(v), v.getString("url"), AsmrFormat.fromYoutube(a), a.getString("url"), seconds)
    }

    /** El manifiesto DASH con vídeo y audio en las URL dadas (de YouTube o del propio teléfono). */
    fun manifest(seconds: Long, v: AsmrFormat, videoUrl: String, a: AsmrFormat, audioUrl: String): String {
        fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
        return buildString {
            append("""<?xml version="1.0" encoding="UTF-8"?>""")
            append("""<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" minBufferTime="PT2S" """)
            append("""profiles="urn:mpeg:dash:profile:isoff-on-demand:2011" mediaPresentationDuration="PT${seconds}S"><Period>""")
            append("""<AdaptationSet id="0" mimeType="video/mp4" startWithSAP="1" subsegmentAlignment="true">""")
            append("""<Representation id="v" codecs="${esc(v.codecs)}" bandwidth="${v.bitrate}" """)
            append("""width="${v.width}" height="${v.height}" frameRate="${v.fps}">""")
            append("<BaseURL>${esc(videoUrl)}</BaseURL>")
            append("""<SegmentBase indexRange="${v.indexRange}"><Initialization range="${v.initRange}"/></SegmentBase>""")
            append("</Representation></AdaptationSet>")
            append("""<AdaptationSet id="1" mimeType="audio/mp4" startWithSAP="1" subsegmentAlignment="true">""")
            append("""<Representation id="a" codecs="${esc(a.codecs)}" bandwidth="${a.bitrate}" audioSamplingRate="${a.rate}">""")
            append("""<AudioChannelConfiguration schemeIdUri="urn:mpeg:dash:23003:3:audio_channel_configuration:2011" value="2"/>""")
            append("<BaseURL>${esc(audioUrl)}</BaseURL>")
            append("""<SegmentBase indexRange="${a.indexRange}"><Initialization range="${a.initRange}"/></SegmentBase>""")
            append("</Representation></AdaptationSet></Period></MPD>")
        }
    }
}

/**
 * Vídeos de ASMR guardados en el teléfono (sin límite de duración). Cada uno son dos archivos (vídeo
 * y audio, tal como los da YouTube) más su ficha: se reproducen sin internet con el mismo manifiesto
 * DASH que en línea, apuntando a los archivos locales (los sirve el servidor de 127.0.0.1).
 *
 * Una descarga solo cuenta cuando su ficha `<id>.json` existe: se escribe la última, así que una
 * descarga cortada no deja un vídeo a medias.
 */
internal class AsmrDownloads(
    filesDir: File,
    private val http: OkHttpClient,
    private val vision: VisionOsClient,
    private val maxHeight: Int,
) {
    private val dir = File(filesDir, "asmr_videos").apply { mkdirs() }

    // Una descarga a la vez: las demás esperan su turno.
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "asmr-download").apply { isDaemon = true } }

    class Progress(@Volatile var done: Long, @Volatile var total: Long, @Volatile var status: String)

    private val active = ConcurrentHashMap<String, Progress>()
    private val cancelled = ConcurrentHashMap.newKeySet<String>()

    fun file(id: String, kind: String): File = File(dir, "$id.$kind")

    private fun metaOf(id: String): JSONObject? = runCatching {
        val f = file(id, "json")
        if (f.exists()) JSONObject(f.readText()) else null
    }.getOrNull()

    fun isSaved(id: String): Boolean = metaOf(id) != null && file(id, "v").exists() && file(id, "a").exists()

    /** Las fichas de todo lo guardado, de la más reciente a la más antigua. */
    fun list(): List<Map<String, Any?>> = (dir.listFiles { f -> f.name.endsWith(".json") } ?: emptyArray())
        .mapNotNull { f -> runCatching { JSONObject(f.readText()) }.getOrNull() }
        .filter { isSaved(it.optString("id")) }
        .sortedByDescending { it.optLong("savedAt") }
        .map { m ->
            val id = m.getString("id")
            val thumb = file(id, "jpg")
            mapOf(
                "id" to id, "title" to m.optString("title"), "duration" to m.optLong("duration"),
                "date" to m.optString("date").takeIf { it.isNotEmpty() },
                "views" to m.optString("views").takeIf { it.isNotEmpty() },
                "thumbnailFile" to thumb.takeIf { it.exists() }?.absolutePath,
                "thumbnail" to m.optString("thumbnail").takeIf { it.isNotEmpty() },
                "bytes" to m.optLong("bytes"), "savedAt" to m.optLong("savedAt"),
            )
        }

    /** El manifiesto del vídeo guardado, con los archivos servidos en [base] (`http://127.0.0.1:p/f/clave`). */
    fun manifestFor(id: String, base: String): String? {
        if (!isSaved(id)) return null
        val m = metaOf(id) ?: return null
        return AsmrFormats.manifest(
            m.getLong("seconds"),
            AsmrFormat.fromJson(m.getJSONObject("v")), "$base/$id.v",
            AsmrFormat.fromJson(m.getJSONObject("a")), "$base/$id.a",
        )
    }

    fun progress(): Map<String, Map<String, Any?>> =
        active.mapValues { (_, p) -> mapOf("done" to p.done, "total" to p.total, "status" to p.status) }

    fun start(id: String, meta: Map<String, String?>, durationSeconds: Long) {
        if (isSaved(id) || active.containsKey(id)) return
        val progress = Progress(0, 0, "queued")
        active[id] = progress
        cancelled.remove(id)
        worker.execute {
            try {
                download(id, meta, durationSeconds, progress)
            } catch (error: Throwable) {
                Log.w(LOG_TAG, "asmr_download success=false id=$id reason=${error.javaClass.simpleName}: ${error.message}")
                cleanup(id)
                // Se deja el motivo un momento para que la pantalla lo lea.
                progress.status = if (cancelled.contains(id)) "cancelled" else "failed"
                Thread.sleep(4_000)
            } finally {
                active.remove(id)
                cancelled.remove(id)
            }
        }
    }

    fun cancel(id: String) {
        if (active.containsKey(id)) cancelled.add(id)
    }

    fun delete(id: String) {
        cancel(id)
        cleanup(id, keepMeta = false)
    }

    private fun cleanup(id: String, keepMeta: Boolean = false) {
        for (kind in listOf("v.part", "a.part")) file(id, kind).delete()
        if (!keepMeta) for (kind in listOf("json", "v", "a", "jpg")) file(id, kind).delete()
    }

    private fun download(id: String, meta: Map<String, String?>, durationSeconds: Long, progress: Progress) {
        val started = System.currentTimeMillis()
        progress.status = "resolving"
        val pick = AsmrFormats.pick(vision.player(id), maxHeight)
        progress.total = pick.video.bytes + pick.audio.bytes
        progress.status = "downloading"
        fetch(id, pick.videoUrl, pick.video.bytes, file(id, "v"), progress)
        fetch(id, pick.audioUrl, pick.audio.bytes, file(id, "a"), progress)
        meta["thumbnail"]?.let { runCatching { saveThumbnail(it, file(id, "jpg")) } }
        // La ficha, la última: con ella la descarga cuenta como completa.
        val json = JSONObject()
            .put("id", id).put("title", meta["title"] ?: "").put("date", meta["date"] ?: "")
            .put("views", meta["views"] ?: "").put("thumbnail", meta["thumbnail"] ?: "")
            .put("channel", meta["channel"] ?: "")
            .put("duration", durationSeconds).put("seconds", pick.seconds)
            .put("bytes", file(id, "v").length() + file(id, "a").length())
            .put("savedAt", System.currentTimeMillis())
            .put("v", pick.video.toJson()).put("a", pick.audio.toJson())
        file(id, "json").writeText(json.toString())
        progress.status = "done"
        Log.i(
            LOG_TAG,
            "asmr_download success=true id=$id bytes=${json.optLong("bytes")} height=${pick.video.height} " +
                "durationMs=${System.currentTimeMillis() - started}",
        )
    }

    /**
     * Baja [url] por tramos de 4 MB con `Range` (YouTube frena las descargas de una sola petición larga)
     * a un `.part` que se renombra al terminar. Cada tramo se reintenta una vez.
     */
    private fun fetch(id: String, url: String, size: Long, target: File, progress: Progress) {
        if (size <= 0) throw IOException("tamaño desconocido")
        val part = File(target.path + ".part")
        part.delete()
        RandomAccessFile(part, "rw").use { out ->
            var start = 0L
            while (start < size) {
                if (cancelled.contains(id)) throw IOException("cancelada")
                val end = minOf(start + CHUNK - 1, size - 1)
                var attempt = 0
                // Lo ya contado de este tramo: si falla y se repite, se descuenta.
                var counted = 0L
                while (true) {
                    try {
                        val request = Request.Builder().url(url)
                            .header("User-Agent", vision.userAgent)
                            .header("Range", "bytes=$start-$end")
                            .build()
                        http.newCall(request).execute().use { response ->
                            if (response.code != 206 && !(response.code == 200 && start == 0L && end == size - 1)) {
                                throw IOException("HTTP ${response.code}")
                            }
                            val body = response.body ?: throw IOException("sin cuerpo")
                            out.seek(start)
                            val buffer = ByteArray(64 * 1024)
                            var written = 0L
                            body.byteStream().use { input ->
                                while (true) {
                                    val n = input.read(buffer)
                                    if (n < 0) break
                                    out.write(buffer, 0, n)
                                    written += n
                                    counted += n
                                    progress.done += n
                                    if (cancelled.contains(id)) throw IOException("cancelada")
                                }
                            }
                            if (written != end - start + 1) throw IOException("tramo incompleto")
                        }
                        break
                    } catch (error: IOException) {
                        if (cancelled.contains(id) || ++attempt >= 2) throw error
                        // El tramo se vuelve a contar desde donde empezaba.
                        progress.done -= counted
                        counted = 0L
                    }
                }
                start = end + 1
            }
        }
        if (target.exists()) target.delete()
        if (!part.renameTo(target)) throw IOException("no se pudo guardar")
    }

    private fun saveThumbnail(url: String, target: File) {
        if (!url.startsWith("https://")) return
        http.newCall(Request.Builder().url(url).build()).execute().use { response ->
            if (!response.isSuccessful) return
            val bytes = response.body?.bytes() ?: return
            if (bytes.size in 1..(2 * 1024 * 1024)) target.writeBytes(bytes)
        }
    }

    private companion object {
        const val LOG_TAG = "MysicPlayback"
        const val CHUNK = 4L * 1024 * 1024
    }
}
