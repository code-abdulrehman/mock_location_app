package com.relocation.app.virtualcamera.hook

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Bundle
import android.os.SystemClock

/** One bounded decoder per authorized target process, shared by its Camera2 outputs. */
internal class Camera2SourceFrames(private val media: HookMedia) : AutoCloseable {
    private var identity = ""
    private var bitmap: Bitmap? = null
    private var decoder: MediaMetadataRetriever? = null
    private var start = 0L
    private var duration = 0L
    private var lastVideoFrame = -1L
    @Synchronized fun position(config: Bundle): Long {
        prepare(config)
        val elapsed = (SystemClock.elapsedRealtime() - start).coerceAtLeast(0)
        return if (duration <= 0) 0 else if (config.getBoolean("loop", true)) elapsed % duration else minOf(elapsed, duration-1)
    }
    private fun prepare(config: Bundle) {
        val next = config.getString("sourceId", "") + ":" + config.getLong("revision")
        if (next == identity) return
        close(); identity = next; start = SystemClock.elapsedRealtime()
        if (config.getBoolean("video")) {
            val next = MediaMetadataRetriever()
            try { media.withSource { next.setDataSource(it) }; decoder = next }
            catch (failure: Exception) { next.release(); throw failure }
            duration = decoder!!.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
        }
    }
    @Synchronized fun <T> use(config: Bundle, action: (Bitmap) -> T): T {
        val pos = position(config)
        if (!config.getBoolean("video") && bitmap == null) bitmap = media.frame(false, 0)
        if (config.getBoolean("video") && (lastVideoFrame < 0 || kotlin.math.abs(pos-lastVideoFrame) >= 100)) {
            val next = decoder?.getScaledFrameAtTime(pos*1000, MediaMetadataRetriever.OPTION_CLOSEST, 1280, 1280)
                ?: error("Selected video frame unavailable")
            bitmap?.recycle(); bitmap = next; lastVideoFrame = pos
        }
        return action(bitmap ?: error("Selected frame unavailable"))
    }
    @Synchronized override fun close() {
        bitmap?.recycle(); bitmap = null
        try { decoder?.release() } catch (_: Exception) {}; decoder = null
        identity = ""; duration = 0; lastVideoFrame = -1
    }
}
