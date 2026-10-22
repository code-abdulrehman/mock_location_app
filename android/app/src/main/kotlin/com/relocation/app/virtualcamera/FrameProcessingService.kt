package com.relocation.app.virtualcamera

import android.app.Service
import android.content.Intent
import android.os.Binder
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import java.io.File
import java.time.ZonedDateTime
import java.util.concurrent.Executors

/**
 * In-process bound service for app-owned capture processing. Its worker runs only
 * on an explicit capture request. It does not impersonate a camera registration
 * service or keep a feed alive when Android has not authorized a native context.
 */
class FrameProcessingService : Service() {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val binder = LocalBinder()
    inner class LocalBinder : Binder() {
        fun capture(
            source: File, video: Boolean, positionMs: Long, rotation: Int,
            mirror: Boolean, time: ZonedDateTime, callback: (Result<String>) -> Unit
        ) {
            worker.execute {
                val result = try {
                    Result.success(CaptureOutputProcessor(this@FrameProcessingService)
                        .capture(source, video, positionMs, rotation, mirror, time))
                } catch (_: OutOfMemoryError) {
                    Result.failure(IllegalStateException("Media exceeds this device's decoding capacity"))
                } catch (e: Exception) { Result.failure(e) }
                main.post { callback(result) }
            }
        }
    }
    override fun onBind(intent: Intent?): IBinder = binder
    override fun onDestroy() {
        // Complete an already accepted export; no recurring decoding is scheduled.
        worker.shutdown()
        super.onDestroy()
    }
}
