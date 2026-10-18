package com.relocation.app.virtualcamera.hook

import android.content.Context
import android.graphics.ImageFormat
import android.graphics.Rect
import android.hardware.camera2.*
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.media.Image
import android.media.ImageReader
import android.os.*
import android.util.Size
import android.view.Surface
import de.robv.android.xposed.XC_MethodHook
import de.robv.android.xposed.XposedBridge
import de.robv.android.xposed.XposedHelpers
import java.lang.ref.WeakReference
import java.time.ZonedDateTime
import java.util.Collections
import java.util.WeakHashMap

/**
 * Opt-in Android 9 compatibility backend. Session/target interception follows
 * the MIT Yaahua/vcam reference; bytes remain behind Relocation's scoped IPC.
 * Native capture results and Image ownership stay with Android/the target.
 * Only public Image.Plane byte consumers are substituted, never HardwareBuffer,
 * RAW, recording, protected content, reprocessing or high-speed sessions.
 */
internal class Camera2Hook(private val context: Context, private val media: HookMedia) {
    private fun <K, V> weak(): MutableMap<K, V> = Collections.synchronizedMap(WeakHashMap<K, V>())
    private val readers = weak<Surface, WeakReference<ImageReader>>()
    private val readerDevices = weak<ImageReader, String>()
    private val builders = weak<CaptureRequest.Builder, String>()
    private val builderTargets = weak<CaptureRequest.Builder, MutableSet<Surface>>()
    private val bindings = weak<Surface, Binding>()
    private val devices = weak<CameraDevice, Boolean>()
    private val blocked = Collections.synchronizedSet(mutableSetOf<String>())
    private val ownReaders = weak<ImageReader, Boolean>()
    private val events = weak<ImageReader, java.util.ArrayDeque<Event>>()
    private val images = weak<Image, Camera2FramePlanes>()
    private val planeData = weak<Image.Plane, Pair<Camera2FramePlanes, Int>>()
    private val capturedData = weak<Camera2FramePlanes, Boolean>()
    private val deliveredData = weak<Camera2FramePlanes, Boolean>()
    @Volatile private var lastPlaneReport = 0L
    private val hookedClasses = Collections.synchronizedSet(mutableSetOf<Class<*>>())
    private val internal = ThreadLocal.withInitial { false }
    private val acquiring = ThreadLocal.withInitial { 0 }
    private val frames = Camera2SourceFrames(media)
    private val watchThread by lazy { HandlerThread("RelocationCamera2Watch").apply { start() } }
    private val watch by lazy { Handler(watchThread.looper) }
    @Volatile private var watching = false
    private data class Event(val time: ZonedDateTime, val position: Long, val rotation: Int)
    private fun enabled() = Build.VERSION.SDK_INT == 28 && media.config().let {
        it.getBoolean("enabled") && it.getBoolean("camera2")
    }
    private fun <T> infrastructure(action: () -> T): T {
        val old = internal.get(); internal.set(true)
        return try { action() } finally { internal.set(old) }
    }
    private fun front(id: String) = try {
        context.getSystemService(CameraManager::class.java).getCameraCharacteristics(id)
            .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
    } catch (_: Exception) { false }
    @Suppress("UNCHECKED_CAST") private fun targets(request: CaptureRequest): Collection<Surface> =
        XposedHelpers.callMethod(request, "getTargets") as Collection<Surface>
    private fun reject(id: String) {
        blocked.add(id)
        synchronized(builders) {
            builders.filterValues { it == id }.keys.toList().forEach { builder ->
                infrastructure {
                    builderTargets[builder]?.toList()?.forEach { original ->
                        bindings[original]?.let { binding ->
                            try { builder.removeTarget(binding.sink.surface); builder.addTarget(original) } catch (_: Exception) {}
                        }
                    }
                }
            }
        }
        synchronized(bindings) { bindings.values.filter { it.device == id }.forEach { it.active = false } }
        media.report("unsupported")
    }
    private fun output(surface: Surface, id: String): Surface {
        if (id in blocked) return surface
        readers[surface]?.get()?.let { reader ->
            readerDevices[reader] = id
            if (reader.imageFormat !in setOf(ImageFormat.JPEG, ImageFormat.YUV_420_888)) reject(id)
            return surface
        }
        bindings[surface]?.let { return it.sink.surface }
        return try {
            val utils = Class.forName("android.hardware.camera2.utils.SurfaceUtils")
            val encoder = XposedHelpers.callStaticMethod(utils, "isSurfaceForHwVideoEncoder", surface) as Boolean
            if (encoder) { reject(id); return surface }
            require(XposedHelpers.callStaticMethod(utils, "isSurfaceForPreview", surface) == true)
            val legacy = Class.forName("android.hardware.camera2.legacy.LegacyCameraDevice")
            val usage = (XposedHelpers.callStaticMethod(legacy, "nativeDetectSurfaceUsageFlags", surface) as Number).toLong()
            require(usage and 0x4000L == 0L) { "Protected surface unsupported" }
            val size = XposedHelpers.callStaticMethod(utils, "getSurfaceSize", surface) as Size
            require(size.width > 0 && size.height > 0)
            val choices = context.getSystemService(CameraManager::class.java).getCameraCharacteristics(id)
                .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)?.getOutputSizes(ImageFormat.YUV_420_888).orEmpty()
            val selected = choices.filter { it.width.toLong()*it.height <= 2_100_000 }.minByOrNull {
                kotlin.math.abs(it.width.toDouble()/it.height-size.width.toDouble()/size.height)*10 +
                    kotlin.math.abs(it.width.toLong()*it.height-size.width.toLong()*size.height)/2_100_000.0
            } ?: error("No bounded preview stream")
            val sink = infrastructure { ImageReader.newInstance(selected.width, selected.height, ImageFormat.YUV_420_888, 2) }
            ownReaders[sink] = true
            sink.setOnImageAvailableListener({ r -> try { r.acquireLatestImage()?.close() } catch (_: Exception) {} }, watch)
            Binding(id, surface, sink).also { bindings[surface] = it; startWatch() }.sink.surface
        } catch (_: Throwable) { reject(id); surface }
    }
    private fun outputs(values: List<Surface>, id: String): List<Surface> {
        val mapped = values.map { output(it, id) }
        return if (id in blocked) values else mapped
    }
    private fun configurations(values: List<OutputConfiguration>, id: String): List<OutputConfiguration> {
        if (values.any { it.surfaces.size != 1 || it.surface == null ||
                XposedHelpers.getObjectField(it, "mPhysicalCameraId") != null }) { reject(id); return values }
        val mapped = outputs(values.map { requireNotNull(it.surface) }, id)
        if (id in blocked) return values
        return values.mapIndexed { i, old -> if (old.surface === mapped[i]) old else OutputConfiguration(old.surfaceGroupId, mapped[i]) }
    }
    fun install() {
        if (Build.VERSION.SDK_INT != 28) return
        XposedHelpers.findAndHookMethod(ImageReader::class.java, "getSurface", object : XC_MethodHook() {
            override fun afterHookedMethod(p: MethodHookParam) {
                if (internal.get() || ownReaders[p.thisObject as ImageReader] == true) return
                (p.result as? Surface)?.let { readers[it] = WeakReference(p.thisObject as ImageReader) }
            }
        })
        for (name in listOf("acquireNextImage", "acquireLatestImage")) {
            XposedHelpers.findAndHookMethod(ImageReader::class.java, name, object : XC_MethodHook() {
                override fun beforeHookedMethod(p: MethodHookParam) { acquiring.set(acquiring.get()+1) }
                override fun afterHookedMethod(p: MethodHookParam) {
                    acquiring.set((acquiring.get()-1).coerceAtLeast(0))
                    if (acquiring.get() != 0 || p.hasThrowable() || ownReaders[p.thisObject as ImageReader] == true) return
                    val image = p.result as? Image ?: return
                    val reader = p.thisObject as ImageReader
                    val id = readerDevices[reader] ?: return
                    if (!enabled() || id in blocked) return
                    try { substitute(image, reader, id, name == "acquireLatestImage") }
                    catch (_: Exception) { image.close(); p.result = null; media.reportCapture("failed"); media.report("error") }
                    catch (_: OutOfMemoryError) { image.close(); p.result = null; media.reportCapture("failed"); media.report("error") }
                }
            })
        }
        val deviceClass = Class.forName("android.hardware.camera2.impl.CameraDeviceImpl")
        XposedBridge.hookAllMethods(deviceClass, "createCaptureRequest", object : XC_MethodHook() {
            override fun afterHookedMethod(p: MethodHookParam) {
                val builder = p.result as? CaptureRequest.Builder ?: return
                builders[builder] = (p.thisObject as CameraDevice).id
                if (enabled()) devices[p.thisObject as CameraDevice] = true
            }
        })
        for (name in listOf("addTarget", "removeTarget")) XposedHelpers.findAndHookMethod(CaptureRequest.Builder::class.java,
            name, Surface::class.java, object : XC_MethodHook() {
                override fun beforeHookedMethod(p: MethodHookParam) {
                    if (internal.get() || !enabled()) return
                    val builder = p.thisObject as CaptureRequest.Builder
                    val id = builders[builder] ?: return
                    val original = p.args[0] as Surface
                    val set = builderTargets.getOrPut(builder) { Collections.synchronizedSet(mutableSetOf()) }
                    if (name == "addTarget") set.add(original) else set.remove(original)
                    p.args[0] = if (name == "addTarget") output(original, id) else bindings[original]?.sink?.surface ?: original
                }
            })
        for (name in listOf("createCaptureSession", "createCaptureSessionByOutputConfigurations", "createConstrainedHighSpeedCaptureSession",
            "createReprocessableCaptureSession", "createReprocessableCaptureSessionByConfigurations")) {
            XposedBridge.hookAllMethods(deviceClass, name, object : XC_MethodHook() {
                override fun beforeHookedMethod(p: MethodHookParam) {
                    if (!enabled()) return
                    val device = p.thisObject as CameraDevice; devices[device] = true
                    startWatch()
                    try {
                        if (name.contains("Reprocessable") || name.contains("HighSpeed")) { reject(device.id); return }
                        if (p.args[0] is SessionConfiguration) {
                            val old = p.args[0] as SessionConfiguration
                            if (old.sessionType != SessionConfiguration.SESSION_REGULAR || old.inputConfiguration != null) { reject(device.id); return }
                            val mapped = configurations(old.outputConfigurations, device.id)
                            if (device.id in blocked) return
                            p.args[0] = SessionConfiguration(old.sessionType, mapped, old.executor, old.stateCallback).apply {
                                old.sessionParameters?.let { sessionParameters = it }
                            }
                        } else if (name.endsWith("ByOutputConfigurations")) {
                            @Suppress("UNCHECKED_CAST") val old = p.args[0] as List<OutputConfiguration>
                            p.args[0] = configurations(old, device.id)
                        } else {
                            @Suppress("UNCHECKED_CAST") val old = p.args[0] as List<Surface>
                            p.args[0] = outputs(old, device.id)
                        }
                    } catch (_: Exception) { reject(device.id) }
                }
            })
        }
        XposedBridge.hookAllMethods(deviceClass, "close", object : XC_MethodHook() {
            override fun beforeHookedMethod(p: MethodHookParam) {
                val device = p.thisObject as CameraDevice
                devices.remove(device)
                val removed = synchronized(bindings) { bindings.entries.filter { it.value.device == device.id }.map { it.key to it.value } }
                removed.forEach { (key, binding) -> bindings.remove(key); binding.close() }
                blocked.remove(device.id)
                if (devices.isEmpty()) frames.close()
            }
        })
        val sessionClass = Class.forName("android.hardware.camera2.impl.CameraCaptureSessionImpl")
        for (name in listOf("capture", "captureBurst", "captureSingleRequest", "captureBurstRequests", "setRepeatingRequest", "setRepeatingBurst", "setSingleRepeatingRequest", "setRepeatingBurstRequests")) {
            XposedBridge.hookAllMethods(sessionClass, name, object : XC_MethodHook() {
                override fun beforeHookedMethod(p: MethodHookParam) {
                    if (!enabled()) return
                    val id = (p.thisObject as CameraCaptureSession).device.id
                    if (id in blocked) return
                    val requests = when (val first = p.args.firstOrNull()) {
                        is CaptureRequest -> listOf(first)
                        is List<*> -> first.filterIsInstance<CaptureRequest>()
                        else -> emptyList()
                    }
                    synchronized(bindings) { bindings.values.filter { it.device == id }.forEach { binding ->
                        if (requests.any { binding.sink.surface in targets(it) }) binding.start()
                    } }
                    if (!name.startsWith("set")) for (request in requests) {
                        val triggeredAt = ZonedDateTime.now()
                        val position = frames.position(media.config())
                        for (surface in targets(request)) readers[surface]?.get()?.let { reader ->
                            if (reader.imageFormat == ImageFormat.JPEG || request.get(CaptureRequest.CONTROL_CAPTURE_INTENT) == CaptureRequest.CONTROL_CAPTURE_INTENT_STILL_CAPTURE) {
                                val event = Event(triggeredAt, position, request.get(CaptureRequest.JPEG_ORIENTATION) ?: 0)
                                synchronized(events) {
                                    events.getOrPut(reader) { java.util.ArrayDeque() }.apply { if (size == 4) removeFirst(); addLast(event) }
                                }
                                media.reportCapture("requested", "android.media.ImageReader")
                            }
                        }
                    }
                }
            })
        }
        for (name in listOf("stopRepeating", "close")) XposedBridge.hookAllMethods(sessionClass, name, object : XC_MethodHook() {
            override fun beforeHookedMethod(p: MethodHookParam) {
                val id = try { (p.thisObject as CameraCaptureSession).device.id } catch (_: Exception) { return }
                synchronized(bindings) { bindings.values.filter { it.device == id }.forEach { it.active = false } }
            }
        })
    }
    private fun substitute(image: Image, reader: ImageReader, id: String, latest: Boolean) {
        val config = media.config()
        val format = image.format
        val event = synchronized(events) { events[reader]?.let { queue ->
            if (latest) queue.pollLast().also { queue.clear() } else queue.pollFirst()
        } }
        val rotate = (config.getInt("rotation") + (event?.rotation ?: 0)) % 360
        val mirror = config.getBoolean("mirror") && front(id)
        val data = when (format) {
            ImageFormat.JPEG -> {
                // JPEG generation uses the trigger time, not import or callback time.
                val captured = event ?: error("No capture event for JPEG")
                val scale = minOf(1.0, 1920.0/maxOf(image.width, image.height))
                Camera2FramePlanes.jpeg(media.jpeg(config.getBoolean("video"), captured.position, rotate, mirror, captured.time,
                    (image.width*scale).toInt().coerceAtLeast(1), (image.height*scale).toInt().coerceAtLeast(1)))
            }
            ImageFormat.YUV_420_888 -> frames.use(config) { Camera2FramePlanes.yuv(it, image.width, image.height, rotate, mirror) }
            else -> { reject(id); return }
        }
        val planes = image.planes
        check(planes.size == data.bytes.size)
        hookImage(image.javaClass)
        images[image] = data
        capturedData[data] = event != null
        planes.forEachIndexed { i, plane -> hookPlane(plane.javaClass); planeData[plane] = data to i }
        if (event != null) media.reportCapture("ready")
    }
    private fun hookImage(type: Class<*>) {
        if (!hookedClasses.add(type)) return
        for (name in listOf("getWidth", "getHeight", "getCropRect")) XposedBridge.hookAllMethods(type, name, object : XC_MethodHook() {
            override fun beforeHookedMethod(p: MethodHookParam) {
                val data = images[p.thisObject as Image] ?: return
                p.result = when (name) { "getWidth" -> data.width; "getHeight" -> data.height; else -> Rect(0,0,data.width,data.height) }
            }
        })
        XposedBridge.hookAllMethods(type, "close", object : XC_MethodHook() {
            override fun beforeHookedMethod(p: MethodHookParam) {
                val data = images.remove(p.thisObject as Image) ?: return
                synchronized(planeData) { planeData.entries.removeAll { it.value.first === data } }
                capturedData.remove(data); deliveredData.remove(data)
            }
        })
    }
    private fun hookPlane(type: Class<*>) {
        if (!hookedClasses.add(type)) return
        for (name in listOf("getBuffer", "getRowStride", "getPixelStride")) XposedBridge.hookAllMethods(type, name, object : XC_MethodHook() {
            override fun beforeHookedMethod(p: MethodHookParam) {
                val (data, index) = planeData[p.thisObject as Image.Plane] ?: return
                p.result = when (name) { "getBuffer" -> data.buffer(index); "getRowStride" -> data.rowStrides[index]; else -> 1 }
                if (name == "getBuffer" && deliveredData.put(data, true) != true) {
                    if (capturedData[data] == true) {
                        media.report("capture2"); media.reportCapture("delivered")
                    } else {
                        val now = SystemClock.elapsedRealtime()
                        if (now-lastPlaneReport >= 1000) { lastPlaneReport = now; media.report("preview2") }
                    }
                }
            }
        })
    }
    @Synchronized private fun startWatch() {
        if (watching) return
        watching = true
        watch.post(object : Runnable {
            override fun run() {
                if (!enabled()) {
                    synchronized(devices) { devices.keys.toList() }.forEach { try { it.close() } catch (_: Exception) {} }
                    media.report("closed"); watching = false; frames.close(); return
                }
                if (devices.isEmpty()) { watching = false; frames.close(); return }
                watch.postDelayed(this, 250)
            }
        })
    }
    private inner class Binding(val device: String, val original: Surface, val sink: ImageReader) : AutoCloseable {
        @Volatile var active = false
        @Volatile private var closed = false
        private val thread = HandlerThread("RelocationCamera2Preview").apply { start() }
        private val handler = Handler(thread.looper)
        fun start() {
            if (closed || active) return
            active = true; handler.post(tick)
        }
        private val tick = object : Runnable {
            override fun run() {
                if (closed || !active) return
                var frame: android.graphics.Bitmap? = null
                try {
                    val config = media.config()
                    if (!enabled() || device in blocked) { active = false; return }
                    frame = frames.use(config) { it.copy(android.graphics.Bitmap.Config.ARGB_8888, false) }
                    if (!original.isValid) { active = false; return }
                    val canvas = original.lockCanvas(null)
                    try {
                        val fitted = HookMedia.fitted(frame!!, canvas.width, canvas.height, config.getInt("rotation"), config.getBoolean("mirror") && front(device))
                        try { canvas.drawBitmap(fitted, 0f, 0f, null) } finally { fitted.recycle() }
                    } finally { original.unlockCanvasAndPost(canvas) }
                    if (active && !closed) media.report("preview2")
                    handler.postDelayed(this, 100)
                } catch (_: Exception) { active = false; media.report("error") }
                  catch (_: OutOfMemoryError) { active = false; media.report("error") }
                  finally { frame?.recycle() }
            }
        }
        override fun close() {
            active = false; closed = true; handler.removeCallbacksAndMessages(null)
            try { sink.close() } catch (_: Exception) {}; thread.quitSafely()
        }
    }
}
