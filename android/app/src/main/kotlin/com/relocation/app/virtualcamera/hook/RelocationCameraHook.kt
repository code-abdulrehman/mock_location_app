package com.relocation.app.virtualcamera.hook

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.Camera
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.os.*
import android.view.Surface
import android.view.SurfaceHolder
import de.robv.android.xposed.IXposedHookLoadPackage
import de.robv.android.xposed.XC_MethodHook
import de.robv.android.xposed.XC_MethodReplacement
import de.robv.android.xposed.XposedHelpers
import de.robv.android.xposed.callbacks.XC_LoadPackage
import java.time.ZonedDateTime
import java.util.WeakHashMap
import java.util.concurrent.Executor

/** Loaded by an already-installed compatible framework, never by ordinary app startup. */
@Suppress("DEPRECATION")
class RelocationCameraHook : IXposedHookLoadPackage {
    override fun handleLoadPackage(param: XC_LoadPackage.LoadPackageParam) {
        if (!param.isFirstApplication || param.packageName in setOf("android", "com.android.systemui")) return
        if (param.packageName == "com.relocation.app") {
            XposedHelpers.findAndHookMethod("com.relocation.app.virtualcamera.hook.ModuleProbe",
                param.classLoader, "active", XC_MethodReplacement.returnConstant(true))
        }
        XposedHelpers.findAndHookMethod(Application::class.java, "attach", Context::class.java,
            object : XC_MethodHook() {
                override fun afterHookedMethod(p: MethodHookParam) {
                    val context = p.args[0] as Context
                    Engine(context, param.packageName).install()
                }
            })
    }

    private class Engine(private val context: Context, private val target: String) {
        private val media = HookMedia(context, target)
        private val sessions = WeakHashMap<Camera, Session>()
        private val frontLenses = WeakHashMap<Camera, Boolean>()
        private fun enabled() = media.config().getBoolean("enabled", false)
        private fun session(camera: Camera) = synchronized(sessions) {
            sessions.getOrPut(camera) { Session(camera, media, frontLenses[camera] == true) }
        }
        fun install() {
            // Application.attach runs before providers are installed. Defer IPC
            // to avoid waiting on our own provider while the app is binding.
            Handler(Looper.getMainLooper()).post { media.report("loaded") }
            XposedHelpers.findAndHookMethod(Camera::class.java, "open", Int::class.javaPrimitiveType,
                object : XC_MethodHook() {
                    override fun afterHookedMethod(p: MethodHookParam) {
                        if (p.hasThrowable()) return
                        val camera = p.result as? Camera ?: return
                        val info = Camera.CameraInfo()
                        Camera.getCameraInfo(p.args[0] as Int, info)
                        synchronized(sessions) { frontLenses[camera] = info.facing == Camera.CameraInfo.CAMERA_FACING_FRONT }
                    }
                })
            XposedHelpers.findAndHookMethod(Camera::class.java, "setPreviewTexture", SurfaceTexture::class.java,
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(p: MethodHookParam) {
                        val camera = p.thisObject as Camera
                        val old = synchronized(sessions) { sessions[camera] }
                        if (old?.restoring == true || !enabled()) return
                        val texture = p.args[0] as? SurfaceTexture ?: return
                        if (texture === old?.fake) return
                        val s = session(camera)
                        s.texture = texture; s.holder = null
                        s.setOutput(Surface(texture), true)
                        p.args[0] = s.fake
                    }
                })
            XposedHelpers.findAndHookMethod(Camera::class.java, "setPreviewDisplay", SurfaceHolder::class.java,
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(p: MethodHookParam) {
                        val camera = p.thisObject as Camera
                        if (synchronized(sessions) { sessions[camera]?.restoring } == true || !enabled()) return
                        val holder = p.args[0] as? SurfaceHolder ?: return
                        val s = session(camera)
                        s.holder = holder; s.texture = null
                        s.setOutput(holder.surface, false)
                        camera.setPreviewTexture(s.fake)
                        p.result = null
                    }
                })
            XposedHelpers.findAndHookMethod(Camera::class.java, "startPreview", object : XC_MethodHook() {
                override fun afterHookedMethod(p: MethodHookParam) {
                    if (p.hasThrowable() || !enabled()) return
                    synchronized(sessions) { sessions[p.thisObject as Camera] }?.start()
                }
            })
            for (name in listOf("setPreviewCallback", "setPreviewCallbackWithBuffer", "setOneShotPreviewCallback")) {
                XposedHelpers.findAndHookMethod(Camera::class.java, name, Camera.PreviewCallback::class.java,
                    object : XC_MethodHook() {
                        override fun beforeHookedMethod(p: MethodHookParam) {
                            val camera = p.thisObject as Camera
                            if (synchronized(sessions) { sessions[camera]?.restoring } == true || !enabled()) return
                            val s = session(camera)
                            s.setCallback(p.args[0] as? Camera.PreviewCallback, name,
                                Handler(Looper.myLooper() ?: Looper.getMainLooper()))
                            // The selected-media clock drives callbacks; physical buffers
                            // are never forwarded and cannot stall the synthetic stream.
                            p.args[0] = null
                        }
                    })
            }
            XposedHelpers.findAndHookMethod(Camera::class.java, "addCallbackBuffer", ByteArray::class.java,
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(p: MethodHookParam) {
                        val camera = p.thisObject as Camera
                        if (synchronized(sessions) { sessions[camera]?.restoring } == true || !enabled()) return
                        val buffer = p.args[0] as? ByteArray ?: return
                        session(camera).buffers.offer(buffer)
                        p.result = null
                    }
                })
            XposedHelpers.findAndHookMethod(Camera::class.java, "takePicture", Camera.ShutterCallback::class.java,
                Camera.PictureCallback::class.java, Camera.PictureCallback::class.java, Camera.PictureCallback::class.java,
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(p: MethodHookParam) {
                        if (!enabled()) return
                        val s = synchronized(sessions) { sessions[p.thisObject as Camera] }
                        val jpeg = p.args[3] as? Camera.PictureCallback
                        if (s == null || !s.intercepted || !s.active || jpeg == null || p.args[1] != null || p.args[2] != null) {
                            media.report("unsupported")
                            p.throwable = RuntimeException("Relocation Camera1 replacement requires a prepared preview and JPEG callback")
                            return
                        }
                        val event = ZonedDateTime.now()
                        val position = s.position()
                        val shutter = p.args[0] as? Camera.ShutterCallback
                        val callbackHandler = Handler(Looper.myLooper() ?: Looper.getMainLooper())
                        p.result = null
                        shutter?.onShutter()
                        s.capture(position, event) { result ->
                            callbackHandler.post { jpeg.onPictureTaken(result, p.thisObject as Camera) }
                        }
                    }
                })
            for (name in listOf("stopPreview", "release")) {
                XposedHelpers.findAndHookMethod(Camera::class.java, name, object : XC_MethodHook() {
                    override fun afterHookedMethod(p: MethodHookParam) {
                        val s = synchronized(sessions) { sessions[p.thisObject as Camera] } ?: return
                        if (s.restoring) return
                        s.pause()
                        if (name == "release") {
                            synchronized(sessions) { sessions.remove(p.thisObject as Camera); frontLenses.remove(p.thisObject as Camera) }
                            s.close()
                        }
                    }
                })
            }
            // Detection only: Camera2/CameraX surfaces are not replaced by this Camera1 backend.
            val unsupported = object : XC_MethodHook() {
                override fun beforeHookedMethod(p: MethodHookParam) {
                    if (enabled()) media.report("unsupported")
                }
            }
            XposedHelpers.findAndHookMethod(CameraManager::class.java, "openCamera", String::class.java,
                CameraDevice.StateCallback::class.java, Handler::class.java, unsupported)
            if (Build.VERSION.SDK_INT >= 28) XposedHelpers.findAndHookMethod(CameraManager::class.java,
                "openCamera", String::class.java, Executor::class.java, CameraDevice.StateCallback::class.java, unsupported)
        }
    }

    private class Session(private val camera: Camera, private val media: HookMedia, private val frontLens: Boolean) {
        val fake = SurfaceTexture(0).apply {
            val size = camera.parameters.previewSize
            setDefaultBufferSize(size.width, size.height)
        }
        var texture: SurfaceTexture? = null
        var holder: SurfaceHolder? = null
        @Volatile var restoring = false
        @Volatile var active = false
        @Volatile var intercepted = true
        @Volatile private var lastFrameReport = 0L
        @Volatile var needsFrames = false
        @Volatile var callbackFrame: ByteArray? = null
        private val thread = HandlerThread("RelocationCamera1").apply { start() }
        private val worker = Handler(thread.looper)
        private var output: Surface? = null
        private var ownsOutput = false
        @Volatile private var config = Bundle.EMPTY
        private var bitmap: Bitmap? = null
        private var identity = ""
        private var frameKey = ""
        @Volatile private var startedAt = 0L
        @Volatile private var duration = 0L
        private var decoder: android.media.MediaMetadataRetriever? = null
        private var closed = false
        val buffers = java.util.concurrent.ConcurrentLinkedQueue<ByteArray>()
        @Volatile private var previewCallback: Camera.PreviewCallback? = null
        @Volatile private var callbackMode = "setPreviewCallback"
        private var callbackHandler = Handler(Looper.getMainLooper())
        private val callbackPending = java.util.concurrent.atomic.AtomicBoolean(false)
        fun setCallback(callback: Camera.PreviewCallback?, mode: String, handler: Handler) {
            previewCallback = callback; callbackMode = mode; callbackHandler = handler
            needsFrames = callback != null
            if (mode != "setPreviewCallbackWithBuffer") buffers.clear()
        }
        private fun deliverCallback() {
            val callback = previewCallback ?: return
            val frame = callbackFrame ?: return
            if (!callbackPending.compareAndSet(false, true)) return
            val buffered = callbackMode == "setPreviewCallbackWithBuffer"
            val output = if (buffered) buffers.poll() else frame.copyOf()
            if (output == null || output.size < frame.size) { callbackPending.set(false); return }
            if (buffered) frame.copyInto(output)
            val oneShot = callbackMode == "setOneShotPreviewCallback"
            callbackHandler.post {
                try {
                    if (active && previewCallback === callback) {
                        if (oneShot) { previewCallback = null; needsFrames = false }
                        callback.onPreviewFrame(output, camera)
                        markFrame()
                    }
                } finally { callbackPending.set(false) }
            }
        }
        @Synchronized fun setOutput(surface: Surface, own: Boolean) {
            if (ownsOutput) output?.release()
            output = surface; ownsOutput = own
        }
        fun start() {
            if (closed) return
            active = true
            worker.removeCallbacks(tick)
            startedAt = SystemClock.elapsedRealtime()
            worker.post(tick)
        }
        fun position(): Long {
            val elapsed = (SystemClock.elapsedRealtime() - startedAt).coerceAtLeast(0)
            return if (duration > 0) {
                if (config.getBoolean("loop", true)) elapsed % duration else minOf(elapsed, duration - 1)
            } else 0
        }
        private val tick = object : Runnable {
            override fun run() {
                if (!active || closed) return
                var transientFrame: Bitmap? = null
                try {
                    val next = media.config()
                    if (!next.getBoolean("enabled", false)) { restoreRealPreview(); return }
                    val nextId = next.getString("sourceId", "") + ":" + next.getLong("revision")
                    config = next
                    if (nextId != identity) {
                        bitmap?.recycle(); bitmap = null
                        try { decoder?.release() } catch (_: Exception) {}; decoder = null
                        callbackFrame = null; frameKey = ""
                        identity = nextId; startedAt = SystemClock.elapsedRealtime()
                        if (next.getBoolean("video")) {
                            decoder = android.media.MediaMetadataRetriever()
                            mediaSource(decoder!!)
                            duration = decoder!!.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
                        } else bitmap = media.frame(false, 0)
                    }
                    val video = next.getBoolean("video")
                    val frame = if (video) {
                        if (Build.VERSION.SDK_INT >= 27) decoder?.getScaledFrameAtTime(position() * 1000,
                            android.media.MediaMetadataRetriever.OPTION_CLOSEST, 1280, 1280)
                        else media.frame(true, position())
                    } else bitmap
                    if (frame == null) error("Frame unavailable")
                    if (video) transientFrame = frame
                    val rotate = next.getInt("rotation")
                    val mirror = next.getBoolean("mirror") && frontLens
                    val surface = synchronized(this@Session) { output }
                    if (surface?.isValid == true) {
                        val canvas = surface.lockCanvas(null)
                        try {
                            canvas.drawColor(Color.BLACK)
                            val swap = rotate % 180 != 0
                            val sw = if (swap) frame.height else frame.width
                            val sh = if (swap) frame.width else frame.height
                            val scale = maxOf(canvas.width.toFloat()/sw, canvas.height.toFloat()/sh)
                            canvas.translate(canvas.width/2f, canvas.height/2f)
                            if (mirror) canvas.scale(-1f,1f)
                            canvas.rotate(rotate.toFloat()); canvas.scale(scale,scale)
                            canvas.drawBitmap(frame, -frame.width/2f, -frame.height/2f, android.graphics.Paint(3))
                        } finally { surface.unlockCanvasAndPost(canvas) }
                        markFrame()
                    }
                    if (needsFrames) {
                        val params = camera.parameters
                        if (params.previewFormat != ImageFormat.NV21) {
                            media.report("unsupported"); pause(false); return
                        }
                        val size = params.previewSize
                        val key = "$identity:${size.width}:${size.height}:$rotate:$mirror"
                        if (video || frameKey != key) {
                            val fitted = HookMedia.fitted(frame, size.width, size.height, rotate, mirror)
                            try { callbackFrame = HookMedia.nv21(fitted); frameKey = key }
                            finally { fitted.recycle() }
                        }
                    }
                    deliverCallback()
                    worker.postDelayed(this, 100) // bounded ten-frame/s guest feed; callbacks reuse latest frame
                } catch (_: Exception) { media.report("error"); pause(false) }
                  catch (_: OutOfMemoryError) { media.report("error"); pause(false) }
                  finally { transientFrame?.recycle() }
            }
        }
        private fun mediaSource(retriever: android.media.MediaMetadataRetriever) {
            // Retriever duplicates the authorized descriptor; never copies gallery originals into targets.
            val fieldContext = media // keep URI access behind the same scoped client
            fieldContext.withSource { retriever.setDataSource(it) }
        }
        fun capture(position: Long, time: ZonedDateTime, callback: (ByteArray?) -> Unit) {
            val options = media.config()
            worker.post {
                val bytes = try {
                    val current = media.config()
                    check(current.getBoolean("enabled") && current.getString("sourceId") == options.getString("sourceId"))
                    media.jpeg(options.getBoolean("video"), position, options.getInt("rotation"), options.getBoolean("mirror") && frontLens, time)
                } catch (_: Exception) { null } catch (_: OutOfMemoryError) { null }
                media.report(if (bytes == null) "error" else "capture")
                callback(bytes)
            }
        }
        fun markFrame() {
            val now = SystemClock.elapsedRealtime()
            if (now - lastFrameReport >= 1000) { lastFrameReport = now; media.report("preview") }
        }
        fun pause(reportClosed: Boolean = true) {
            active = false
            worker.removeCallbacks(tick)
            worker.post {
                bitmap?.recycle(); bitmap = null
                try { decoder?.release() } catch (_: Exception) {}; decoder = null
                callbackFrame = null; identity = ""; frameKey = ""
            }
            if (reportClosed) media.report("closed")
        }
        private fun restoreRealPreview() {
            restoring = true
            active = false
            try {
                camera.stopPreview()
                if (holder != null) camera.setPreviewDisplay(holder) else camera.setPreviewTexture(texture)
                when (callbackMode) {
                    "setPreviewCallbackWithBuffer" -> {
                        camera.setPreviewCallbackWithBuffer(previewCallback)
                        while (true) camera.addCallbackBuffer(buffers.poll() ?: break)
                    }
                    "setOneShotPreviewCallback" -> camera.setOneShotPreviewCallback(previewCallback)
                    else -> camera.setPreviewCallback(previewCallback)
                }
                camera.startPreview()
                intercepted = false
            } catch (_: Exception) { media.report("error") }
            finally { restoring = false; pause(false) }
        }
        fun close() {
            closed = true; pause()
            previewCallback = null; buffers.clear()
            worker.post {
                synchronized(this) { if (ownsOutput) output?.release(); output = null }
                fake.release(); thread.quitSafely()
            }
        }
    }
}
