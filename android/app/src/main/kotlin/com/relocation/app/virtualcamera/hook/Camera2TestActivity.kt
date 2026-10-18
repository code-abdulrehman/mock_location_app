package com.relocation.app.virtualcamera.hook

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.*
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.media.ImageReader
import android.os.*
import android.view.Surface
import android.view.TextureView
import android.widget.*
import androidx.exifinterface.media.ExifInterface
import com.relocation.app.virtualcamera.GeneratedJpegPublisher
import java.util.concurrent.Executor

/** Real Camera2 consumer, not an internal source-preview shortcut. No automatic saves. */
class Camera2TestActivity : Activity(), TextureView.SurfaceTextureListener {
    private val thread = HandlerThread("RelocationCamera2Test").apply { start() }
    private val worker = Handler(thread.looper)
    private lateinit var status: TextView
    private lateinit var preview: TextureView
    private lateinit var captured: ImageView
    private lateinit var captureButton: Button
    private lateinit var saveButton: Button
    private var device: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var reader: ImageReader? = null
    private var surface: Surface? = null
    private var bitmap: Bitmap? = null
    private var jpeg: ByteArray? = null
    @Volatile private var foreground = false
    @Volatile private var capturing = false
    private var cameraIndex = 0
    private var modernSession = true
    private var opening = false
    private var captureGeneration = 0L
    private fun message(text: String) = runOnUiThread { status.text = text }
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val layout = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(16,16,16,16) }
        status = TextView(this).apply { text = "Camera2 test requires experimental compatibility ON and an active Relocation guest module." }
        layout.addView(status)
        preview = TextureView(this).apply { surfaceTextureListener = this@Camera2TestActivity }
        layout.addView(preview, LinearLayout.LayoutParams(-1,0,1f))
        captured = ImageView(this).apply { adjustViewBounds = true }
        layout.addView(captured, LinearLayout.LayoutParams(-1,150))
        captureButton = Button(this).apply { text = "Capture Camera2 JPEG"; isEnabled = false; setOnClickListener { capture() } }
        saveButton = Button(this).apply { text = "Save received JPEG to Gallery"; isEnabled = false; setOnClickListener { save() } }
        layout.addView(captureButton); layout.addView(saveButton)
        layout.addView(Button(this).apply { text = "Switch front/rear"; setOnClickListener {
            cameraIndex++; restart()
        } })
        layout.addView(Button(this).apply { text = "Switch session API (current: SessionConfiguration)"; setOnClickListener {
            modernSession = !modernSession; text = "Switch session API (current: ${if (modernSession) "SessionConfiguration" else "legacy list"})"; restart()
        } })
        layout.addView(Button(this).apply { text = "Close Camera2 test"; setOnClickListener { finish() } })
        setContentView(layout)
    }
    private fun restart() {
        captureButton.isEnabled = false
        worker.post { release(); preview.surfaceTexture?.let { open(it) } }
    }
    @Suppress("MissingPermission") private fun open(texture: SurfaceTexture) {
        if (!foreground || device != null || opening) return
        if (Build.VERSION.SDK_INT != 28 || !ModuleProbe.active() || !HookConfigProvider.store(this).getBoolean("camera2", false) || !HookConfigProvider.store(this).getBoolean("enabled", false)) {
            message("Requires Android 9, active Relocation module, selected media, Virtual Camera ON and experimental Camera2 compatibility ON."); return
        }
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) { message("Allow Camera permission in Relocation setup."); return }
        try {
            val manager = getSystemService(CameraManager::class.java)
            val ids = manager.cameraIdList
            check(ids.isNotEmpty())
            val id = ids[cameraIndex % ids.size]
            val map = manager.getCameraCharacteristics(id).get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)!!
            val size = map.getOutputSizes(ImageFormat.JPEG).filter { it.width.toLong()*it.height <= 2_100_000 }.minByOrNull { kotlin.math.abs(it.width-640)+kotlin.math.abs(it.height-480) }
                ?: error("No bounded JPEG output")
            texture.setDefaultBufferSize(size.width, size.height)
            surface = Surface(texture)
            reader = ImageReader.newInstance(size.width,size.height,ImageFormat.JPEG,2).apply {
                setOnImageAvailableListener({ output -> receive(output) }, worker)
            }
            opening = true
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    opening = false
                    if (!foreground) { camera.close(); return }
                    device = camera
                    val callback = object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(created: CameraCaptureSession) {
                            if (device !== camera || !foreground) { created.close(); return }
                            session = created
                            try {
                                val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply { addTarget(surface!!) }.build()
                                created.setRepeatingRequest(request, null, worker)
                                runOnUiThread { captureButton.isEnabled = true; status.text = "Real Camera2 session configured. Verify the selected preview, then capture. Gallery save is a separate action." }
                            } catch (_: Exception) { message("Camera2 repeating preview failed; inspect target diagnostics.") }
                        }
                        override fun onConfigureFailed(failed: CameraCaptureSession) { message("Camera2 session configuration failed on this guest/HAL.") }
                    }
                    try {
                        val outputs = listOf(surface!!, reader!!.surface)
                        if (modernSession) camera.createCaptureSession(SessionConfiguration(SessionConfiguration.SESSION_REGULAR,
                            outputs.map { OutputConfiguration(it) }, Executor { worker.post(it) }, callback))
                        else @Suppress("DEPRECATION") camera.createCaptureSession(outputs, callback, worker)
                    } catch (_: Exception) { message("Camera2 session unavailable; inspect guest camera support.") }
                }
                override fun onDisconnected(camera: CameraDevice) { opening = false; camera.close(); device = null; message("Camera2 disconnected; reopen the test.") }
                override fun onError(camera: CameraDevice, error: Int) { opening = false; camera.close(); device = null; message("Camera2 device error $error; no capture saved.") }
            }, worker)
        } catch (_: Exception) { message("Guest Camera2 could not open. No replacement/capture confirmed."); release() }
    }
    private fun capture() {
        if (capturing) return
        capturing = true; captureButton.isEnabled = false
        status.text = "Waiting for Camera2 JPEG…"
        worker.post {
            val generation = ++captureGeneration
            try {
                val camera = device ?: error("Camera closed")
                val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                    addTarget(reader!!.surface); set(CaptureRequest.JPEG_ORIENTATION, 0)
                }.build()
                session!!.capture(request, object : CameraCaptureSession.CaptureCallback() {
                    override fun onCaptureFailed(session: CameraCaptureSession, request: CaptureRequest, failure: CaptureFailure) {
                        capturing = false; runOnUiThread { captureButton.isEnabled = true; status.text = "Camera2 capture failed; no Gallery save." }
                    }
                }, worker)
                worker.postDelayed({ if (capturing && captureGeneration == generation) {
                    capturing = false; runOnUiThread { captureButton.isEnabled = true; status.text = "Camera2 JPEG timed out. Check guest/HAL and module diagnostics; no save confirmed." }
                } }, 10_000)
            } catch (_: Exception) { capturing = false; runOnUiThread { captureButton.isEnabled = true; status.text = "Camera2 capture request failed." } }
        }
    }
    private fun receive(output: ImageReader) {
        if (reader !== output) return
        try {
            val data = output.acquireNextImage()?.use { image ->
                val buffer = image.planes[0].buffer
                require(buffer.remaining() in 1..32_000_000)
                ByteArray(buffer.remaining()).also { buffer.get(it) }
            } ?: return
            val exif = ExifInterface(data.inputStream())
            check(exif.getAttribute(ExifInterface.TAG_SOFTWARE)?.contains("simulated") == true)
            check(exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL) != null)
            val next = BitmapFactory.decodeByteArray(data,0,data.size) ?: error("Invalid JPEG")
            capturing = false
            runOnUiThread {
                if (!foreground) { next.recycle(); return@runOnUiThread }
                captured.setImageDrawable(null); bitmap?.recycle(); bitmap = next; jpeg = data
                captured.setImageBitmap(next); captureButton.isEnabled = true; saveButton.isEnabled = true
                status.text = "Camera2 simulated JPEG received; capture timestamp/provenance present. Not saved yet."
            }
        } catch (_: Exception) { capturing = false; runOnUiThread {
            captureButton.isEnabled = true; status.text = "Camera2 output was not a valid simulated JPEG. No save performed."
        } }
    }
    private fun save() {
        if (Build.VERSION.SDK_INT < 29 && checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 42); return
        }
        val bytes = jpeg ?: return
        saveButton.isEnabled = false
        worker.post {
            try {
                GeneratedJpegPublisher.publish(this, bytes)
                message("Received Camera2 JPEG saved to Gallery. Capture time retained; source unchanged.")
            } catch (_: Exception) { message("Gallery save failed; check storage permission. Received JPEG retained for retry.") }
            finally { runOnUiThread { saveButton.isEnabled = true } }
        }
    }
    private fun release() {
        try { session?.close() } catch (_: Exception) {}; session = null
        try { device?.close() } catch (_: Exception) {}; device = null
        try { reader?.close() } catch (_: Exception) {}; reader = null
        surface?.release(); surface = null; capturing = false; opening = false; captureGeneration++
    }
    override fun onResume() { super.onResume(); foreground = true; preview.surfaceTexture?.let { texture -> worker.post { open(texture) } } }
    override fun onPause() { foreground = false; worker.post { release() }; super.onPause() }
    override fun onDestroy() { worker.post { release() }; thread.quitSafely(); captured.setImageDrawable(null); bitmap?.recycle(); super.onDestroy() }
    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) { worker.post { open(texture) } }
    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit
    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean { worker.post { release() }; return true }
}
