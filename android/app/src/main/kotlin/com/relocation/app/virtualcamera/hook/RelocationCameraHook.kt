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
        private fun eventHandler(camera: Camera): Handler = try {
            // Camera1 dispatches events on the looper selected when it opened,
            // which can differ from the thread requesting autofocus/capture.
            XposedHelpers.getObjectField(camera, "mEventHandler") as? Handler
                ?: Handler(Looper.getMainLooper())
        } catch (_: Exception) { Handler(Looper.getMainLooper()) }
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
                override fun beforeHookedMethod(p: MethodHookParam) {
                    val s = synchronized(sessions) { sessions[p.thisObject as Camera] } ?: return
                    if (s.restoring || !s.intercepted || !enabled()) return
                    // Synthetic surfaces/callbacks have their own clock. Starting
                    // the HAL on an undrained dummy texture can block subsequent
                    // stopPreview/restart operations, especially in Android VMs.
                    p.result = null
                    s.start()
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
                                eventHandler(camera))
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
            // Autofocus must follow the simulated source, not a physical HAL
            // preview redirected to an undrained dummy texture inside a VM.
            XposedHelpers.findAndHookMethod(Camera::class.java, "autoFocus", Camera.AutoFocusCallback::class.java,
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(p: MethodHookParam) {
                        val camera = p.thisObject as Camera
                        val s = synchronized(sessions) { sessions[camera] }
                        if (!enabled() || s?.active != true || !s.intercepted) return
                        val callback = p.args[0] as? Camera.AutoFocusCallback
                        val generation = s.focusGeneration.incrementAndGet()
                        p.result = null
                        eventHandler(camera).post {
                            if (enabled() && s.active && s.intercepted && s.focusGeneration.get() == generation) callback?.onAutoFocus(true, camera)
                        }
                    }
                })
            XposedHelpers.findAndHookMethod(Camera::class.java, "cancelAutoFocus", object : XC_MethodHook() {
                override fun beforeHookedMethod(p: MethodHookParam) {
                    val s = synchronized(sessions) { sessions[p.thisObject as Camera] }
                    if (enabled() && s?.active == true && s.intercepted) {
                        s.focusGeneration.incrementAndGet()
                        p.result = null
                    }
                }
            })
            XposedHelpers.findAndHookMethod(Camera::class.java, "takePicture", Camera.ShutterCallback::class.java,
                Camera.PictureCallback::class.java, Camera.PictureCallback::class.java, Camera.PictureCallback::class.java,
                object : XC_MethodHook() {
                    override fun beforeHookedMethod(p: MethodHookParam) {
                        if (!enabled()) return
                        val s = synchronized(sessions) { sessions[p.thisObject as Camera] }
                        val jpeg = p.args[3] as? Camera.PictureCallback
                        if (s == null || !s.intercepted || !s.active || jpeg == null) {
                            media.reportCapture("failed")
                            media.report("unsupported")
                            p.throwable = RuntimeException("Relocation Camera1 replacement requires a prepared preview and JPEG callback")
                            return
                        }
                        val event = ZonedDateTime.now()
                        media.reportCapture("requested", jpeg.javaClass.name)
                        val position = s.position()
                        val shutter = p.args[0] as? Camera.ShutterCallback
                        val raw = p.args[1] as? Camera.PictureCallback
                        val postview = p.args[2] as? Camera.PictureCallback
                        val camera = p.thisObject as Camera
                        val previewSize = if (postview != null) try { camera.parameters.previewSize } catch (_: Exception) { null } else null
                        val callbackHandler = eventHandler(camera)
                        p.result = null
                        // Camera1 stops preview at capture; the target explicitly
                        // restarts it after receiving JPEG. Match that lifecycle.
                        s.pause(false)
                        // Shutter is asynchronous, like Camera's normal event handler.
                        callbackHandler.post { shutter?.onShutter() }
                        s.capture(position, event, previewSize) { result, thumbnail ->
                            callbackHandler.post {
                                // RAW is unavailable (Camera1 explicitly permits null RAW data).
                                // A selected-media NV21 postview is provided when its size is safe.
                                // Auxiliary callbacks must not reject an otherwise valid JPEG request.
                                var auxiliaryFailed = false
                                try { raw?.onPictureTaken(null, camera) }
                                catch (_: Exception) { auxiliaryFailed = true }
                                try { postview?.onPictureTaken(thumbnail, camera) }
                                catch (_: Exception) { auxiliaryFailed = true }
                                try {
                                    jpeg.onPictureTaken(result, camera)
                                    media.reportCapture(if (result == null) "failed" else if (auxiliaryFailed) "auxiliary_failed" else "delivered")
                                } catch (_: Exception) { media.reportCapture("callback_failed"); media.report("error") }
                            }
                        }
                    }
                })
            for (name in listOf("stopPreview", "release")) {
                XposedHelpers.findAndHookMethod(Camera::class.java, name, object : XC_MethodHook() {
                    override fun beforeHookedMethod(p: MethodHookParam) {
                        if (name != "stopPreview") return
                        val s = synchronized(sessions) { sessions[p.thisObject as Camera] } ?: return
                        if (!s.restoring && s.intercepted) p.result = null
                    }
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
            try { Camera2Hook(context, media).install() }
            catch (_: Throwable) { if (media.config().getBoolean("camera2")) media.report("unsupported") }
            // A separate opt-in backend handles supported API28 Camera2 paths.
            val unsupported = object : XC_MethodHook() {
                override fun beforeHookedMethod(p: MethodHookParam) {
                    if (enabled() && (Build.VERSION.SDK_INT != 28 || !media.config().getBoolean("camera2"))) media.report("unsupported")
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
        // A target may stop consuming its preview surface after shutter. Never
        // queue JPEG delivery behind a blocking Surface.lockCanvas operation.
        private val captureWorker = java.util.concurrent.Executors.newSingleThreadExecutor()
        private val capturePending = java.util.concurrent.atomic.AtomicBoolean(false)
        private val renderWorker = java.util.concurrent.Executors.newSingleThreadExecutor()
        private val renderPending = java.util.concurrent.atomic.AtomicBoolean(false)
        val focusGeneration = java.util.concurrent.atomic.AtomicLong(0)
        private var output: Surface? = null
        private var ownsOutput = false
        @Volatile private var config = Bundle.EMPTY
        private var bitmap: Bitmap? = null
        private var identity = ""
        private var frameKey = ""
        @Volatile private var startedAt = 0L
        @Volatile private var duration = 0L
        private var decoder: android.media.MediaMetadataRetriever? = null
        @Volatile private var closed = false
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
                    if (surface?.isValid == true) render(frame, surface, rotate, mirror)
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
        private fun render(frame: Bitmap, surface: Surface, rotation: Int, mirror: Boolean) {
            // A consumer can stop acquiring buffers while it waits for the first
            // preview callback or JPEG. Never block the callback/media clock on
            // that consumer's Surface.lockCanvas. Keep at most one owned frame.
            if (!renderPending.compareAndSet(false, true)) return
            val owned = try { frame.copy(Bitmap.Config.ARGB_8888, false) }
                catch (_: Exception) { null } catch (_: OutOfMemoryError) { null }
            if (owned == null) { renderPending.set(false); return }
            try {
                renderWorker.execute {
                    try {
                        if (!active || closed || !surface.isValid) return@execute
                        val canvas = surface.lockCanvas(null)
                        try {
                            canvas.drawColor(Color.BLACK)
                            val swap = rotation % 180 != 0
                            val sw = if (swap) owned.height else owned.width
                            val sh = if (swap) owned.width else owned.height
                            val scale = maxOf(canvas.width.toFloat()/sw, canvas.height.toFloat()/sh)
                            canvas.translate(canvas.width/2f, canvas.height/2f)
                            if (mirror) canvas.scale(-1f,1f)
                            canvas.rotate(rotation.toFloat()); canvas.scale(scale,scale)
                            canvas.drawBitmap(owned, -owned.width/2f, -owned.height/2f, android.graphics.Paint(3))
                        } finally { surface.unlockCanvasAndPost(canvas) }
                        if (active && !closed) markFrame()
                    } catch (_: Exception) {
                        if (active && !closed && surface.isValid) media.report("error")
                    } finally { owned.recycle(); renderPending.set(false) }
                }
            } catch (_: java.util.concurrent.RejectedExecutionException) {
                owned.recycle(); renderPending.set(false)
            }
        }
        private fun mediaSource(retriever: android.media.MediaMetadataRetriever) {
            // Retriever duplicates the authorized descriptor; never copies gallery originals into targets.
            val fieldContext = media // keep URI access behind the same scoped client
            fieldContext.withSource { retriever.setDataSource(it) }
        }
        fun capture(position: Long, time: ZonedDateTime, postviewSize: Camera.Size?, callback: (ByteArray?, ByteArray?) -> Unit) {
            if (closed || !capturePending.compareAndSet(false, true)) {
                media.reportCapture("failed"); callback(null, null); return
            }
            val options = media.config()
            try {
                captureWorker.execute {
                    try {
                        val bytes = try {
                            val current = media.config()
                            check(!closed && current.getBoolean("enabled") && current.getString("sourceId") == options.getString("sourceId"))
                            media.jpeg(options.getBoolean("video"), position, options.getInt("rotation"), options.getBoolean("mirror") && frontLens, time)
                        } catch (_: Exception) { null } catch (_: OutOfMemoryError) { null }
                        val thumbnail = if (bytes != null && postviewSize != null) {
                            try { HookMedia.postview(bytes, postviewSize.width, postviewSize.height) }
                            catch (_: Exception) { null } catch (_: OutOfMemoryError) { null }
                        } else null
                        if (!closed) {
                            media.reportCapture(if (bytes == null) "failed" else "ready")
                            media.report(if (bytes == null) "error" else "capture")
                            callback(bytes, thumbnail)
                        }
                    } finally { capturePending.set(false) }
                }
            } catch (_: java.util.concurrent.RejectedExecutionException) {
                capturePending.set(false); media.reportCapture("failed"); callback(null, null)
            }
        }
        fun markFrame() {
            val now = SystemClock.elapsedRealtime()
            if (now - lastFrameReport >= 1000) { lastFrameReport = now; media.report("preview") }
        }
        fun pause(reportClosed: Boolean = true) {
            focusGeneration.incrementAndGet()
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
            captureWorker.shutdownNow()
            // Let a queued render enter its closed check/finally so its owned
            // bitmap is always recycled, even when close races submission.
            renderWorker.shutdown()
            previewCallback = null; buffers.clear()
            worker.post {
                synchronized(this) { if (ownsOutput) output?.release(); output = null }
                fake.release(); thread.quitSafely()
            }
        }
    }
}
