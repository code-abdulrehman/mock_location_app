package com.relocation.app.virtualcamera

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.Build

/** Enumerates this runtime's exposed cameras only. Does not open a camera or request root. */
class CameraRuntimeDiagnostics(private val context: Context) {
    fun inspect(): Map<String, Any> {
        val granted = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        val result = mutableMapOf<String, Any>(
            "Runtime device" to Build.MODEL,
            "Runtime API" to Build.VERSION.SDK_INT,
            "Runtime scope" to "This Android instance only. A connected host does not prove access to a VM guest.",
            "Camera permission" to if (granted) "Granted in this Android instance" else "Not granted in this Android instance",
            "External replacement" to "Relocation Camera1 module bundled; compatible framework and explicit target scope required. Camera2/CameraX unsupported.",
            "runtimeCameraChecked" to false
        )
        if (!granted) {
            result["Exposed cameras"] = "Not checked; grant Camera permission in this Android instance"
            return result
        }
        try {
            val manager = context.getSystemService(CameraManager::class.java)
                ?: error("No camera service")
            val lenses = manager.cameraIdList.map { id ->
                when (manager.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING)) {
                    CameraCharacteristics.LENS_FACING_FRONT -> "front"
                    CameraCharacteristics.LENS_FACING_BACK -> "rear"
                    CameraCharacteristics.LENS_FACING_EXTERNAL -> "external"
                    else -> "unspecified"
                }
            }
            result["runtimeCameraChecked"] = true
            result["runtimeCameraCount"] = lenses.size
            result["Exposed cameras"] = if (lenses.isEmpty())
                "None. In a VM, check guest camera forwarding before testing replacement."
                else "${lenses.size}: ${lenses.joinToString()}. Enumeration does not verify preview or replacement."
        } catch (_: RuntimeException) {
            result["Exposed cameras"] = "Camera service query failed in this Android instance; check guest camera forwarding and permissions."
        } catch (_: android.hardware.camera2.CameraAccessException) {
            result["Exposed cameras"] = "Camera service unavailable in this Android instance; retry after closing other camera apps."
        }
        return result
    }
}
