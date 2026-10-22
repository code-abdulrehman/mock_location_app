package com.relocation.app.virtualcamera.hook

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import java.io.File

/** Narrow read-only media bridge, gated by UID ownership, explicit targets, and ON consent. */
class HookConfigProvider : ContentProvider() {
    override fun onCreate() = true
    private fun app() = requireNotNull(context)
    private fun caller(requested: String?): String {
        val packages = app().packageManager.getPackagesForUid(Binder.getCallingUid())?.toSet() ?: emptySet()
        val targets = store(app()).getStringSet("targets", emptySet()) ?: emptySet()
        val target = requested ?: packages.firstOrNull { it in targets || it == app().packageName }
        if (!authorized(packages, target, targets, app().packageName)) throw SecurityException("Target not authorized")
        return target!!
    }
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        val target = caller(arg)
        val settings = store(app())
        return when (method) {
            "config" -> {
                val sourcePrefs = app().getSharedPreferences("virtual_camera", 0)
                val source = sourcePrefs.getString("source", null)
                Bundle().apply {
                    putBoolean("enabled", settings.getBoolean("enabled", false) && source != null)
                    putBoolean("video", sourcePrefs.getBoolean("video", false))
                    putBoolean("loop", settings.getBoolean("loop", true))
                    putBoolean("mirror", settings.getBoolean("mirror", false))
                    putBoolean("camera2", settings.getBoolean("camera2", false))
                    putInt("rotation", settings.getInt("rotation", 0))
                    putString("sourceId", source.orEmpty())
                    putLong("revision", settings.getLong("revision", 0))
                }
            }
            "report" -> {
                val phase = extras?.getString("phase") ?: "error"
                if (phase !in setOf("loaded", "preview", "capture", "preview2", "capture2", "closed", "error", "unsupported")) {
                    throw IllegalArgumentException("Invalid phase")
                }
                // No user media, filesystem paths or arbitrary exception text are accepted.
                settings.edit().putString("phase.$target", phase)
                    .putInt("engine.$target", extras?.getInt("engine", 0)?.takeIf { it in 0..5 } ?: 0)
                    .putLong("seen.$target", SystemClock.elapsedRealtime()).apply()
                Bundle.EMPTY
            }
            "captureReport" -> {
                val stage = extras?.getString("stage") ?: "failed"
                require(stage in setOf("requested", "ready", "delivered", "failed", "callback_failed", "auxiliary_failed"))
                val edit = settings.edit().putString("capture.$target", stage)
                    .putLong("captureSeen.$target", SystemClock.elapsedRealtime())
                    .putLong("captureWallTime.$target", System.currentTimeMillis())
                if (stage == "requested") {
                    val callback = extras?.getString("callbackClass").orEmpty()
                    require(callback.length <= 240 && callback.matches(Regex("[A-Za-z0-9_.$]+")))
                    edit.putString("callbackClass.$target", callback)
                        .putLong("captureCount.$target", settings.getLong("captureCount.$target", 0) + 1)
                }
                edit.apply()
                Bundle.EMPTY
            }
            else -> throw IllegalArgumentException("Unknown operation")
        }
    }
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        require(mode == "r" && uri.path == "/source")
        caller(uri.getQueryParameter("target"))
        check(store(app()).getBoolean("enabled", false)) { "Virtual camera disabled" }
        val name = app().getSharedPreferences("virtual_camera", 0).getString("source", null)
            ?: error("No source")
        val dir = File(app().filesDir, "virtual_camera").canonicalFile
        val source = File(dir, name).canonicalFile
        check(source.parentFile == dir && source.isFile) { "Invalid source" }
        return ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY)
    }
    override fun getType(uri: Uri) = "application/octet-stream"
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, args: Array<out String>?, order: String?): Cursor? = throw UnsupportedOperationException()
    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, args: Array<out String>?) = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<out String>?) = throw UnsupportedOperationException()
    companion object {
        const val AUTHORITY = "com.relocation.app.virtualfeed"
        fun store(context: Context) = context.getSharedPreferences("camera_hook", 0)
        fun authorized(owned: Set<String>, requested: String?, selected: Set<String>, owner: String) =
            requested != null && requested in owned && (requested == owner || requested in selected)
        fun configure(context: Context, enabled: Boolean, loop: Boolean, mirror: Boolean, rotation: Int, camera2: Boolean = false) {
            val prefs = store(context)
            check(prefs.edit().putBoolean("enabled", enabled).putBoolean("loop", loop)
                .putBoolean("mirror", mirror).putInt("rotation", rotation)
                .putBoolean("camera2", camera2)
                .putLong("revision", prefs.getLong("revision", 0) + 1).commit())
        }
        fun targets(context: Context, targets: Set<String>) {
            require(targets.size <= 100 && targets.all { it.matches(Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$")) })
            val prefs = store(context)
            check(prefs.edit().putStringSet("targets", targets)
                .putLong("revision", prefs.getLong("revision", 0) + 1).commit())
        }
        fun status(context: Context): Map<String, Any> {
            val prefs = store(context)
            val targets = (prefs.getStringSet("targets", emptySet()) ?: emptySet()) + context.packageName
            val now = SystemClock.elapsedRealtime()
            val states = targets.associateWith { pkg ->
                val age = now - prefs.getLong("seen.$pkg", -100_000)
                val recent = age in 0..5_000
                val phase = prefs.getString("phase.$pkg", "never")!!
                val captureAge = now - prefs.getLong("captureSeen.$pkg", -100_000)
                mapOf("phase" to phase, "recent" to recent,
                    "engine" to prefs.getInt("engine.$pkg", 0),
                    "captureCount" to prefs.getLong("captureCount.$pkg", 0),
                    "captureWallTime" to prefs.getLong("captureWallTime.$pkg", 0),
                    "callbackClass" to prefs.getString("callbackClass.$pkg", "unreported").orEmpty(),
                    "captureStage" to if (captureAge >= 0) prefs.getString("capture.$pkg", "none")!! else "none",
                    "active" to (prefs.getBoolean("enabled", false) && recent && phase in setOf("preview", "capture", "preview2", "capture2")))
            }
            val loaded = ModuleProbe.active() || states.values.any { it["recent"] == true }
            return mapOf("hookFrameworkActive" to loaded,
                "hookCamera2Enabled" to prefs.getBoolean("camera2", false),
                "Camera2 compatibility" to if (android.os.Build.VERSION.SDK_INT != 28) "Experimental backend currently limited to Android 9/API 28" else if (prefs.getBoolean("camera2", false)) "Experimental standard preview + JPEG/YUV planes; verify each selected app. Recording/RAW/private buffers unsupported." else "Disabled; enable experimental Camera2 compatibility explicitly",
                "hookFeedActive" to states.any { (pkg, state) -> pkg != context.packageName && state["active"] == true },
                "hookCamera2FeedActive" to states.any { (pkg, state) -> pkg != context.packageName && state["active"] == true && state["phase"] in setOf("preview2", "capture2") },
                "hookInternalFeedActive" to (states[context.packageName]?.get("active") == true),
                "hookTargets" to states,
                "Camera capture diagnostics" to states.entries.joinToString("\n") { (pkg, state) ->
                    "$pkg: engine=${state["engine"]}; count=${state["captureCount"]}; stage=${state["captureStage"]}; eventMs=${state["captureWallTime"]}; callback=${state["callbackClass"]}"
                },
                "Relocation module" to if (loaded) "Loaded; Camera1 preview/JPEG. Optional Android 9 Camera2 compatibility requires per-app testing." else "Not active in this process. Enable Relocation in a compatible guest framework and select target scope.")
        }
    }
}
