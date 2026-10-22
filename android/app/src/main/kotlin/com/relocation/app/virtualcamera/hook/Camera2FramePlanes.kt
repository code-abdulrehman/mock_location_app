package com.relocation.app.virtualcamera.hook

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import java.nio.ByteBuffer

/** Owned immutable bytes; no Image/Plane subclassing or borrowed native buffers. */
internal data class Camera2FramePlanes(val width: Int, val height: Int, val format: Int,
    val bytes: List<ByteArray>, val rowStrides: List<Int>) {
    private val buffers by lazy { bytes.map { value ->
        ByteBuffer.allocateDirect(value.size).apply { put(value); flip() }.asReadOnlyBuffer()
    } }
    fun buffer(index: Int): ByteBuffer = buffers[index].duplicate()
    companion object {
        fun jpeg(bytes: ByteArray): Camera2FramePlanes {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            require(bounds.outWidth > 0 && bounds.outHeight > 0)
            return Camera2FramePlanes(bounds.outWidth, bounds.outHeight, ImageFormat.JPEG, listOf(bytes), listOf(0))
        }
        fun yuv(source: Bitmap, width: Int, height: Int, rotation: Int, mirror: Boolean): Camera2FramePlanes {
            require(width > 0 && height > 0 && width % 2 == 0 && height % 2 == 0 && width.toLong()*height <= 4_000_000)
            val fitted = HookMedia.fitted(source, width, height, rotation, mirror)
            val nv21 = try { HookMedia.nv21(fitted) } finally { fitted.recycle() }
            val size = width * height
            val u = ByteArray(size/4); val v = ByteArray(size/4)
            for (i in u.indices) { v[i] = nv21[size + i*2]; u[i] = nv21[size + i*2 + 1] }
            return Camera2FramePlanes(width, height, ImageFormat.YUV_420_888,
                listOf(nv21.copyOfRange(0, size), u, v), listOf(width, width/2, width/2))
        }
    }
}
