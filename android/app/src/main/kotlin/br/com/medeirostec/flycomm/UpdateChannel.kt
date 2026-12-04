package br.com.medeirostec.flycomm

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Canal `flycomm/update`: o que só o nativo sabe fazer na atualização pelo app.
 * Lê a versão instalada, diz se o piloto já autorizou "instalar apps
 * desconhecidos" para o flycomm, abre essa tela e entrega o APK ao instalador
 * do sistema por um FileProvider.
 */
class UpdateChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private var pendingPermission: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        // O engine é o compartilhado do audio_service e sobrevive à activity:
        // se ela morrer com a tela de permissão aberta, o Dart continua vivo
        // esperando esta resposta, e sem ela o "Atualizar" fica travado até o
        // app ser reaberto. Responde com o estado atual da permissão.
        val pending = pendingPermission
        pendingPermission = null
        pending?.success(canInstall())
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installedVersion" -> installedVersion(result)
            "canInstall" -> result.success(canInstall())
            "requestInstallPermission" -> requestInstallPermission(result)
            "install" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("update", "install needs path", null)
                    return
                }
                install(path, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun installedVersion(result: MethodChannel.Result) {
        try {
            val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
            result.success(
                mapOf(
                    "versionCode" to PackageInfoCompat.getLongVersionCode(info),
                    "versionName" to (info.versionName ?: ""),
                ),
            )
        } catch (e: Exception) {
            result.error("update", "could not read the installed version: ${e.message}", null)
        }
    }

    // Abaixo do Android 8 não existe a autorização por app: vale a do sistema.
    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            activity.packageManager.canRequestPackageInstalls()

    private fun requestInstallPermission(result: MethodChannel.Result) {
        if (pendingPermission != null) {
            result.error("BUSY", "a permission request is already open", null)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(true)
            return
        }
        pendingPermission = result
        try {
            activity.startActivityForResult(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                ),
                REQUEST_CODE,
            )
        } catch (e: Exception) {
            pendingPermission = null
            result.error("update", "could not open the settings screen: ${e.message}", null)
        }
    }

    /** Chamado pela MainActivity; o resultCode não é confiável nesta tela. */
    fun onActivityResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val result = pendingPermission ?: return true
        pendingPermission = null
        result.success(canInstall())
        return true
    }

    private fun install(path: String, result: MethodChannel.Result) {
        try {
            val uri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.updates",
                File(path),
            )
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(intent)
            result.success(null)
        } catch (e: Exception) {
            result.error("update", "could not open the installer: ${e.message}", null)
        }
    }

    companion object {
        const val CHANNEL_NAME = "flycomm/update"
        private const val REQUEST_CODE = 7421
    }
}
