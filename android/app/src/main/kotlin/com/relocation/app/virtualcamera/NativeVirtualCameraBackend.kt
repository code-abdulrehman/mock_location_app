package com.relocation.app.virtualcamera

import android.app.role.RoleManager
import android.companion.virtual.VirtualDeviceManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.annotation.RequiresApi

/** Official SDK discovery only. No hidden-API calls or privileged permission grants. */
class NativeVirtualCameraBackend(private val context: Context) {
    data class Capability(
        val sdk: Int,
        val managerAvailable: Boolean,
        val createDevicePermission: Boolean,
        val streamingRoleHeld: Boolean,
        val hardwareSupport: Boolean?,
        val visibleDeviceCount: Int,
        // Checked against public SDKs 36 and 37.2: creation API is not exported.
        val publicCreationApi: Boolean = false
    ) {
        val reason: String get() = when {
            sdk < 34 -> "Android API $sdk has no public VirtualDeviceManager API. Using internal simulation."
            !managerAvailable -> "VirtualDeviceManager is unavailable on this device. Using internal simulation."
            hardwareSupport == false -> "This device reports no native virtual-camera support. Using internal simulation."
            !publicCreationApi -> "Virtual-camera creation is a restricted System API, absent from the public SDK. Using internal simulation."
            !createDevicePermission -> "Android has not granted virtual-device creation access. Using internal simulation."
            else -> "No authorized native camera session is registered. Using internal simulation."
        }
        fun asMap(): Map<String, Any> = mapOf(
            "nativeSessionActive" to false,
            "nativeCreationApiAvailable" to publicCreationApi,
            "nativeFallbackReason" to reason,
            "nativeManagerAvailable" to managerAvailable,
            "nativeCreateDevicePermission" to createDevicePermission,
            "nativeStreamingRoleHeld" to streamingRoleHeld,
            "nativeHardwareSupport" to (hardwareSupport?.toString() ?: "No public support query on this Android version"),
            "nativeVisibleDeviceCount" to visibleDeviceCount,
            "nativeSdk" to sdk
        )
    }

    fun detect(): Capability {
        if (Build.VERSION.SDK_INT < 34) return Capability(Build.VERSION.SDK_INT, false, false, false, null, 0)
        return discover()
    }

    @RequiresApi(34)
    private fun discover(): Capability {
        val granted = context.checkSelfPermission("android.permission.CREATE_VIRTUAL_DEVICE") == PackageManager.PERMISSION_GRANTED
        val role = try {
            context.getSystemService(RoleManager::class.java)
                ?.isRoleHeld("android.app.role.COMPANION_DEVICE_APP_STREAMING") == true
        } catch (_: RuntimeException) { false }
        val manager = try { context.getSystemService(VirtualDeviceManager::class.java) } catch (_: RuntimeException) { null }
        val count = try { manager?.virtualDevices?.size ?: 0 } catch (_: RuntimeException) { 0 }
        // This method is PUBLIC in SDK 37.2. Reflection keeps the app's compile SDK
        // unchanged and never enables access to non-SDK camera creation methods.
        val supported = if (Build.VERSION.SDK_INT >= 37) try {
            VirtualDeviceManager::class.java.getMethod("isVirtualCameraSupported").invoke(null) as? Boolean
        } catch (_: ReflectiveOperationException) { null }
          catch (_: LinkageError) { null }
        else null
        return Capability(Build.VERSION.SDK_INT, manager != null, granted, role, supported, count)
    }
}
