package com.mysic.mysic

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Actualización desde dentro de la app: recibe la ruta de un APK ya descargado y comprobado
 * (la huella SHA-256 se valida en Dart) y lo instala con una sesión de [PackageInstaller].
 *
 * Canal `com.mysic/updater`, método `install` con `path`. Responde `"success"`, `"cancelled"`
 * (el usuario dijo que no) o un error con el motivo que da el sistema. La primera vez Android
 * pregunta al usuario y, si hace falta, le pide el permiso de instalar apps desconocidas.
 */
class AppUpdater(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val action = "${activity.packageName}.UPDATE_STATUS"

    private var pending: MethodChannel.Result? = null
    private var sessionId = -1
    private var registered = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
            if (id != sessionId) return
            when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    val confirm = confirmationIntent(intent)
                    if (confirm == null) {
                        finish { it.error("NO_CONFIRMATION", "El sistema no abrió la confirmación de instalación.", null) }
                    } else {
                        try {
                            activity.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        } catch (e: Exception) {
                            abandon(id)
                            finish { it.error("NO_CONFIRMATION", "No se pudo abrir el instalador del sistema.", null) }
                        }
                    }
                }
                PackageInstaller.STATUS_SUCCESS -> finish { it.success("success") }
                PackageInstaller.STATUS_FAILURE_ABORTED -> finish { it.success("cancelled") }
                else -> {
                    val detail = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                    finish { it.error("INSTALL_FAILED", describe(status, detail), null) }
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "install") {
            result.notImplemented()
            return
        }
        val path = call.argument<String>("path")
        val apk = path?.let { File(it) }
        if (apk == null || !apk.isFile || apk.length() == 0L) {
            result.error("NO_APK", "No se encontró el APK descargado.", null)
            return
        }
        if (pending != null) {
            result.error("BUSY", "Ya hay una instalación en marcha.", null)
            return
        }
        pending = result
        sessionId = -1
        register()
        worker.execute {
            try {
                commit(apk)
            } catch (e: Exception) {
                main.post {
                    if (pending === result) {
                        finish { it.error("INSTALL_FAILED", e.message ?: e.toString(), null) }
                    }
                }
            }
        }
    }

    /** Copia el APK a una sesión nueva y la confirma; el veredicto llega al [receiver]. */
    private fun commit(apk: File) {
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(activity.packageName)
            setSize(apk.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
        }
        val id = installer.createSession(params)
        try {
            // El receptor filtra por sesión: se anota antes de confirmar, por si responde ya.
            main.post { if (sessionId == -1) sessionId = id }
            installer.openSession(id).use { session ->
                apk.inputStream().use { input ->
                    session.openWrite("base.apk", 0, apk.length()).use { output ->
                        input.copyTo(output, 64 * 1024)
                        session.fsync(output)
                    }
                }
                var flags = PendingIntent.FLAG_UPDATE_CURRENT
                // El sistema añade sus extras al intent: en Android 12+ debe ser mutable.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
                val status = PendingIntent.getBroadcast(
                    activity,
                    id,
                    Intent(action).setPackage(activity.packageName),
                    flags,
                )
                session.commit(status.intentSender)
            }
        } catch (e: Exception) {
            abandon(id)
            throw e
        }
    }

    private fun confirmationIntent(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_INTENT)
        }

    private fun describe(status: Int, detail: String?): String {
        val reason = when (status) {
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "El teléfono bloqueó la instalación."
            PackageInstaller.STATUS_FAILURE_CONFLICT ->
                "La versión nueva no es compatible con la instalada (firma distinta o versión anterior)."
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "Esta versión no es compatible con tu teléfono."
            PackageInstaller.STATUS_FAILURE_INVALID -> "El APK no es válido."
            PackageInstaller.STATUS_FAILURE_STORAGE -> "No hay espacio suficiente en el teléfono."
            else -> "El sistema no pudo instalar la actualización."
        }
        return if (detail.isNullOrBlank()) reason else "$reason ($detail)"
    }

    private fun abandon(id: Int) {
        if (id < 0) return
        try {
            activity.packageManager.packageInstaller.abandonSession(id)
        } catch (_: Exception) {
            // La sesión ya no existe.
        }
    }

    private fun finish(reply: (MethodChannel.Result) -> Unit) {
        val result = pending ?: return
        pending = null
        sessionId = -1
        try {
            reply(result)
        } catch (_: Exception) {
            // El motor de Flutter ya se cerró.
        }
    }

    private fun register() {
        if (registered) return
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            // Antes de Android 13 no existe la marca; el intent va dirigido solo a este paquete.
            @Suppress("UnspecifiedRegisterReceiverFlag")
            activity.registerReceiver(receiver, filter)
        }
        registered = true
    }

    fun close() {
        if (registered) {
            try {
                activity.unregisterReceiver(receiver)
            } catch (_: Exception) {
                // Ya no estaba registrado.
            }
            registered = false
        }
        // Sin actividad ya no llega el veredicto: Dart no se queda esperando para siempre.
        finish { it.success("cancelled") }
        worker.shutdown()
    }
}
