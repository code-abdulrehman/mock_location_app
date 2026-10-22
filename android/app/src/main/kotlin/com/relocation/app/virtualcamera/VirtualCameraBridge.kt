package com.relocation.app.virtualcamera

import android.app.Activity
import android.content.Intent
import android.content.ComponentName
import android.content.ServiceConnection
import android.content.Context
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.time.ZonedDateTime
import java.util.concurrent.Executors

/** App-private imports and app-owned exports only. Never requests root. */
class VirtualCameraBridge(private val activity: Activity) {
    private val worker = Executors.newSingleThreadExecutor()
    private val prefs = activity.getSharedPreferences("virtual_camera", 0)
    private val directory = File(activity.filesDir, "virtual_camera").apply { mkdirs() }
    private val selection = MediaSelectionManager(activity, directory, prefs)
    private var pending: MethodChannel.Result? = null
    private var videoSelection = false
    private var captureService: FrameProcessingService.LocalBinder? = null
    private var captureInFlight: MethodChannel.Result? = null
    private var binding = false
    private val serviceHandler = Handler(Looper.getMainLooper())
    private val bindTimeout = Runnable { finishCapture(Result.failure(IllegalStateException("Capture service timed out"))) }
    private var queuedCapture: Pair<MethodCall, ZonedDateTime>? = null
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            serviceHandler.removeCallbacks(bindTimeout)
            captureService = service as? FrameProcessingService.LocalBinder
            val queued = queuedCapture
            queuedCapture = null
            if (queued != null) dispatchCapture(queued.first, queued.second)
        }
        override fun onServiceDisconnected(name: ComponentName?) {
            captureService = null
            finishCapture(Result.failure(IllegalStateException("Capture service disconnected")))
        }
        override fun onBindingDied(name: ComponentName?) {
            finishCapture(Result.failure(IllegalStateException("Capture service stopped")))
        }
        override fun onNullBinding(name: ComponentName?) {
            finishCapture(Result.failure(IllegalStateException("Capture service unavailable")))
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "select" -> {
                if (pending != null) { result.error("BUSY", "Media picker already open", null); return }
                pending = result
                videoSelection = call.argument<Boolean>("video") == true
                val intent = if (Build.VERSION.SDK_INT >= 33) Intent(MediaStore.ACTION_PICK_IMAGES)
                    else Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                intent.type = if (videoSelection) "video/*" else "image/*"
                try { activity.startActivityForResult(intent, 7301) }
                catch (_: Exception) { pending = null; result.error("PICKER", "Media picker unavailable", null) }
            }
            "restore" -> background(result) { selection.restore() }
            "frame" -> background(result) {
                val name = prefs.getString("source", null) ?: error("Select media first")
                val file = File(directory, name).canonicalFile
                check(file.parentFile == directory.canonicalFile && file.isFile) { "Selected media missing; select it again" }
                val video = prefs.getBoolean("video", false)
                val originalDate = if (video) null else androidx.exifinterface.media.ExifInterface(file)
                    .getAttribute(androidx.exifinterface.media.ExifInterface.TAG_DATETIME_ORIGINAL)
                val decoded = VirtualFrameProvider.frame(file, video, call.argument<Number>("positionMs")?.toLong() ?: 0)
                val matrix = android.graphics.Matrix().apply {
                    postRotate((call.argument<Number>("rotation")?.toInt() ?: 0).toFloat())
                    if (call.argument<Boolean>("mirror") == true) postScale(-1f, 1f)
                }
                var transformed: android.graphics.Bitmap? = null
                try {
                    transformed = android.graphics.Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
                    val bytes = java.io.ByteArrayOutputStream()
                    check(transformed.compress(android.graphics.Bitmap.CompressFormat.JPEG, 94, bytes))
                    mapOf("bytes" to bytes.toByteArray(), "originalDate" to originalDate, "video" to video)
                } finally {
                    if (transformed !== decoded) transformed?.recycle()
                    decoded.recycle()
                }
            }
            "remove" -> background(result) { selection.remove(); null }
            "capture" -> {
                // Timestamp belongs to the request, before queuing decoding work.
                val captureTime = call.argument<Number>("captureTimeMs")?.toLong()?.let {
                    java.time.Instant.ofEpochMilli(it).atZone(java.time.ZoneId.systemDefault())
                } ?: ZonedDateTime.now()
                if (captureInFlight != null) { result.error("BUSY", "A capture is already in progress", null); return }
                captureInFlight = result
                if (captureService != null) dispatchCapture(call, captureTime)
                else {
                    queuedCapture = call to captureTime
                    serviceHandler.postDelayed(bindTimeout, 10_000)
                    try {
                        binding = activity.bindService(Intent(activity, FrameProcessingService::class.java), connection, Context.BIND_AUTO_CREATE)
                        if (!binding) finishCapture(Result.failure(IllegalStateException("Capture service unavailable")))
                    } catch (_: RuntimeException) { finishCapture(Result.failure(IllegalStateException("Capture service unavailable"))) }
                }
            }
            "configureHook" -> {
                com.relocation.app.virtualcamera.hook.HookConfigProvider.configure(activity,
                    call.argument<Boolean>("enabled") == true, call.argument<Boolean>("loop") != false,
                    call.argument<Boolean>("mirror") == true, call.argument<Number>("rotation")?.toInt() ?: 0,
                    call.argument<Boolean>("camera2") == true)
                result.success(null)
            }
            "setHookTargets" -> {
                com.relocation.app.virtualcamera.hook.HookConfigProvider.targets(activity,
                    (call.argument<List<String>>("packages") ?: emptyList()).toSet())
                result.success(null)
            }
            "hookStatus" -> result.success(com.relocation.app.virtualcamera.hook.HookConfigProvider.status(activity))
            "testHook" -> {
                activity.startActivity(Intent(activity, com.relocation.app.virtualcamera.hook.Camera1TestActivity::class.java))
                result.success(null)
            }
            "testCamera2Hook" -> {
                activity.startActivity(Intent(activity, com.relocation.app.virtualcamera.hook.Camera2TestActivity::class.java))
                result.success(null)
            }
            "targetApps" -> background(result) { TargetAppCatalog(activity).list() }
            "capabilities" -> background(result) { CameraCapabilityDetector(activity).detect() }
            "setupStatus" -> result.success(mapOf(
                "legacyStorage" to (Build.VERSION.SDK_INT < 29),
                "battery" to activity.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(activity.packageName),
                "developer" to (Settings.Global.getInt(activity.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1)
            ))
            "batterySettings" -> {
                try { activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)); result.success(null) }
                catch (_: Exception) { result.error("SETTINGS", "Battery settings unavailable", null) }
            }
            "share" -> {
                try {
                    val uri = Uri.parse(call.argument<String>("uri") ?: error("No capture to share"))
                    check(uri.scheme == "content" && uri.authority == "media")
                    activity.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                        type = "image/jpeg"; putExtra(Intent.EXTRA_STREAM, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }, "Share simulated capture"))
                    result.success(null)
                } catch (_: Exception) { result.error("SHARE_FAILED", "No compatible sharing app or saved capture available", null) }
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != 7301) return false
        val result = pending ?: return true
        pending = null
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) { result.success(null); return true }
        val video = videoSelection
        background(result) { selection.importSource(uri, video) }
        return true
    }

    private fun dispatchCapture(call: MethodCall, time: ZonedDateTime) {
        val name = prefs.getString("source", null)
        if (name == null) { finishCapture(Result.failure(IllegalStateException("Select media first"))); return }
        captureService?.capture(
            File(directory, name), prefs.getBoolean("video", false),
            call.argument<Number>("positionMs")?.toLong() ?: 0,
            call.argument<Number>("rotation")?.toInt() ?: 0,
            call.argument<Boolean>("mirror") == true, time, ::finishCapture
        ) ?: finishCapture(Result.failure(IllegalStateException("Capture service unavailable")))
    }

    private fun finishCapture(outcome: Result<String>) {
        serviceHandler.removeCallbacks(bindTimeout)
        val result = captureInFlight
        captureInFlight = null
        queuedCapture = null
        captureService = null
        if (binding) { activity.unbindService(connection); binding = false }
        outcome.fold(
            onSuccess = { result?.success(it) },
            onFailure = { result?.error("CAPTURE_FAILED", "Capture failed. Check the selected media, permissions and available storage.", null) }
        )
    }

    private fun background(result: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            try { val value = action(); activity.runOnUiThread { result.success(value) } }
            catch (e: Exception) {
                // Only our fixed messages are exposed; decoder/provider exceptions may contain private paths.
                val known = setOf("Selected media missing; select it again", "Media exceeds 512 MB import limit", "Unsupported or corrupted image", "Video has no decodable frame", "Select media first")
                val message = when {
                    e is SecurityException -> "Media access denied. Re-select the source; Android 8–9 exports also require storage permission."
                    e.message in known -> e.message!!
                    else -> "Media operation failed. Check the source, available storage and permissions, then retry."
                }
                activity.runOnUiThread { result.error("MEDIA_ERROR", message, null) }
            }
            catch (_: OutOfMemoryError) { activity.runOnUiThread { result.error("MEDIA_MEMORY", "Media exceeds this device's decoding capacity", null) } }
        }
    }
    fun close() {
        pending?.error("CANCELLED", "Media picker closed", null)
        pending = null
        finishCapture(Result.failure(IllegalStateException("Capture session closed")))
        worker.shutdown()
    }
}
