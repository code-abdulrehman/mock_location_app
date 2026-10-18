package com.relocation.app.virtualcamera.hook

import android.app.Activity
import android.graphics.BitmapFactory
import android.hardware.Camera
import android.os.Bundle
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.*
import androidx.exifinterface.media.ExifInterface

/** Explicit Camera1 consumer to test the SAME embedded hooks as scoped target apps. */
@Suppress("DEPRECATION")
class Camera1TestActivity : Activity(), SurfaceHolder.Callback {
    private var camera: Camera? = null
    private var holder: SurfaceHolder? = null
    private var cameraIndex = 0
    private lateinit var status: TextView
    private lateinit var image: ImageView
    private var capturedBitmap: android.graphics.Bitmap? = null
    private val requestThread = android.os.HandlerThread("RelocationCaptureRequest").apply { start() }
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val layout = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(16,16,16,16) }
        status = TextView(this).apply { text = "Relocation module Camera1 test. No photos are saved automatically." }
        layout.addView(status)
        val surface = SurfaceView(this)
        layout.addView(surface, LinearLayout.LayoutParams(-1, 0, 1f))
        image = ImageView(this).apply { adjustViewBounds = true }
        layout.addView(image, LinearLayout.LayoutParams(-1, 180))
        layout.addView(Button(this).apply {
            text = "Capture simulated JPEG"
            setOnClickListener {
                val current = camera ?: return@setOnClickListener
                status.text = "Waiting for virtual autofocus before JPEG capture…"
                try {
                    current.autoFocus { success, focused ->
                        if (camera !== focused) return@autoFocus
                        // Exercise the real Camera1 contract: a request on a
                        // different looper must still callback on the open looper.
                        if (success) android.os.Handler(requestThread.looper).post { capture(focused) }
                        else status.text = "Autofocus failed; capture was not requested."
                    }
                } catch (_: RuntimeException) { status.text = "Camera1 autofocus unavailable." }

            }
        })
        layout.addView(Button(this).apply {
            text = "Switch front/rear"
            setOnClickListener {
                if (Camera.getNumberOfCameras() > 1) {
                    release(); cameraIndex = (cameraIndex + 1) % Camera.getNumberOfCameras()
                    holder?.let { open(it) }
                }
            }
        })
        layout.addView(Button(this).apply { text = "Close test"; setOnClickListener { finish() } })
        setContentView(layout)
        surface.holder.addCallback(this)
    }
    private fun capture(current: Camera) {
        try {
                    var rawReceived = false
                    var postviewReceived = false
                    current.takePicture(null,
                        Camera.PictureCallback { data, _ -> rawReceived = data == null },
                        Camera.PictureCallback { data, _ -> postviewReceived = data != null },
                        Camera.PictureCallback { data, source ->
                        if (android.os.Looper.myLooper() != android.os.Looper.getMainLooper()) {
                            runOnUiThread { status.text = "FAILED: Camera1 callback used request thread instead of camera event thread." }
                            return@PictureCallback
                        }
                        if (data == null) { status.text = "Replacement capture failed"; return@PictureCallback }
                        val marked = try { ExifInterface(data.inputStream()).getAttribute(ExifInterface.TAG_SOFTWARE)?.contains("simulated") == true } catch (_: Exception) { false }
                        if (!marked) { status.text = "FAILED: output is not marked simulated"; return@PictureCallback }
                        capturedBitmap?.recycle()
                        capturedBitmap = BitmapFactory.decodeByteArray(data, 0, data.size)
                        image.setImageBitmap(capturedBitmap)
                        status.text = "Simulated JPEG received through Camera1 hook; capture-event metadata present. RAW unavailable notification: $rawReceived; postview received: $postviewReceived."
                        try { source.startPreview() } catch (_: Exception) {}
                    })
                } catch (_: RuntimeException) { runOnUiThread { status.text = "Camera1 capture unavailable. Check source and module scope." } }
    }
    override fun surfaceCreated(holder: SurfaceHolder) {
        this.holder = holder
        open(holder)
    }
    private fun open(holder: SurfaceHolder) {
        if (!ModuleProbe.active()) { status.text = "Relocation module NOT loaded in this process. Enable it and scope Relocation in the guest framework, then restart this app."; return }
        if (!HookConfigProvider.store(this).getBoolean("enabled", false)) { status.text = "Turn Virtual Camera ON with Automatic or Relocation module, and select media first."; return }
        try {
            status.text = "Camera1 opened; waiting for first preview callback…"
            camera = Camera.open(cameraIndex).also { source ->
                source.setPreviewDisplay(holder)
                source.setOneShotPreviewCallback { data, _ ->
                    status.text = if (data != null && data.isNotEmpty())
                        "Camera1 first preview callback received. Confirm selected media, then capture."
                    else "FAILED: Camera1 first preview callback contained no frame."
                }
                source.startPreview()
            }
        } catch (_: Exception) { status.text = "Guest Camera1 could not open. Check VM camera forwarding and permission."; release() }
    }
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
    override fun surfaceDestroyed(holder: SurfaceHolder) { this.holder = null; release() }
    private fun release() { try { camera?.stopPreview() } catch (_: Exception) {}; try { camera?.release() } catch (_: Exception) {}; camera = null }
    override fun onResume() { super.onResume(); if (camera == null) holder?.takeIf { it.surface.isValid }?.let { open(it) } }
    override fun onPause() { release(); super.onPause() }
    override fun onDestroy() { release(); requestThread.quitSafely(); image.setImageDrawable(null); capturedBitmap?.recycle(); super.onDestroy() }
}
