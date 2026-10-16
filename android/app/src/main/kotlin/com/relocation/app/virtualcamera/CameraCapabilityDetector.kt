package com.relocation.app.virtualcamera

import android.content.Context
import android.os.Build
import android.provider.Settings
import java.io.File

/** Hints are never elevated to proof of root access or an active hook. */
class CameraCapabilityDetector(private val context: Context) {
    private fun installed(name: String): Boolean = try {
        @Suppress("DEPRECATION")
        context.packageManager.getPackageInfo(name, 0); true
    } catch (_: Exception) { false }
    fun detect(): Map<String, Any> {
        val magisk = installed("com.topjohnwu.magisk")
        val kernelSu = installed("me.weishu.kernelsu") || installed("com.rifsxd.ksunext")
        val lsposed = installed("org.lsposed.manager")
        val lspatch = installed("org.lsposed.lspatch")
        val suHint = listOf("/system/bin/su", "/system/xbin/su", "/sbin/su").any { File(it).exists() }
        return NativeVirtualCameraBackend(context).detect().asMap() + mapOf(
            "Android" to "${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "Root access" to "Not requested / not verified",
            "Root hints" to if (suHint || magisk || kernelSu) "Detected; do not establish root access" else "No visible hints; root may be hidden",
            "Magisk manager" to if (magisk) "Visible; access unverified" else "Not visible",
            "KernelSU manager" to if (kernelSu) "Visible; access unverified" else "Not visible",
            "LSPosed manager" to if (lsposed) "Visible; module activation unverified" else "Not visible",
            "LSPatch manager" to if (lspatch) "Visible; target injection unverified" else "Not visible",
            "Framework" to "No verified target-process handshake",
            "externalAvailable" to false,
            "Developer Options" to (Settings.Global.getInt(context.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1)
        )
    }
}
