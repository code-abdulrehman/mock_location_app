package com.relocation.app.virtualcamera.hook

import android.content.Context
import android.graphics.*
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Bundle
import androidx.exifinterface.media.ExifInterface
import com.relocation.app.virtualcamera.CaptureMetadataWriter
import java.io.ByteArrayOutputStream
import java.io.File
import java.time.ZonedDateTime

internal class HookMedia(private val context: Context, private val target: String) {
    private val uri = Uri.parse("content://${HookConfigProvider.AUTHORITY}")
    val sourceUri: Uri = uri.buildUpon().appendPath("source").appendQueryParameter("target", target).build()
    fun withSource(action: (java.io.FileDescriptor) -> Unit) {
        context.contentResolver.openFileDescriptor(sourceUri, "r")!!.use { action(it.fileDescriptor) }
    }
    fun config(): Bundle = try {
        context.contentResolver.call(uri, "config", target, null) ?: Bundle.EMPTY
    } catch (_: Exception) { Bundle.EMPTY }
    fun report(phase: String) {
        try { context.contentResolver.call(uri, "report", target, Bundle().apply { putString("phase", phase); putInt("engine", 5) }) }
        catch (_: Exception) { /* No fallback to public storage or unscoped IPC. */ }
    }
    fun reportCapture(stage: String, callbackClass: String? = null) {
        try { context.contentResolver.call(uri, "captureReport", target, Bundle().apply {
            putString("stage", stage)
            callbackClass?.let { putString("callbackClass", it) }
        }) }
        catch (_: Exception) { }
    }
    fun frame(video: Boolean, positionMs: Long): Bitmap {
        return context.contentResolver.openFileDescriptor(sourceUri, "r")!!.use { fd ->
            if (video) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(fd.fileDescriptor)
                    if (android.os.Build.VERSION.SDK_INT >= 27) {
                        retriever.getScaledFrameAtTime(positionMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST,
                            1280, 1280) ?: error("No video frame")
                    } else {
                        val raw = retriever.getFrameAtTime(positionMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST) ?: error("No video frame")
                        val scale = minOf(1f, 1280f / maxOf(raw.width, raw.height))
                        if (scale == 1f) raw else Bitmap.createScaledBitmap(raw,
                            (raw.width * scale).toInt().coerceAtLeast(1), (raw.height * scale).toInt().coerceAtLeast(1), true).also { raw.recycle() }
                    }
                } finally { retriever.release() }
            } else {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFileDescriptor(fd.fileDescriptor, null, bounds)
                val options = BitmapFactory.Options().apply { inSampleSize = 1 }
                while (maxOf(bounds.outWidth, bounds.outHeight) / options.inSampleSize > 1920) options.inSampleSize *= 2
                val raw = BitmapFactory.decodeFileDescriptor(fd.fileDescriptor, null, options) ?: error("Invalid image")
                val orientation = ExifInterface(fd.fileDescriptor).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
                val matrix = Matrix()
                when (orientation) {
                    2 -> matrix.setScale(-1f, 1f)
                    3 -> matrix.setRotate(180f)
                    4 -> matrix.setScale(1f, -1f)
                    5 -> { matrix.setRotate(90f); matrix.postScale(-1f, 1f) }
                    6 -> matrix.setRotate(90f)
                    7 -> { matrix.setRotate(270f); matrix.postScale(-1f, 1f) }
                    8 -> matrix.setRotate(270f)
                }
                if (matrix.isIdentity) raw else Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true).also { raw.recycle() }
            }
        }
    }
    fun jpeg(video: Boolean, position: Long, rotation: Int, mirror: Boolean, time: ZonedDateTime,
        outputWidth: Int = 0, outputHeight: Int = 0): ByteArray {
        val originalDate = try {
            if (video) null else context.contentResolver.openFileDescriptor(sourceUri, "r")?.use {
                ExifInterface(it.fileDescriptor).getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
            }
        } catch (_: Exception) { null }
        val bitmap = frame(video, position)
        val matrix = Matrix().apply { postRotate(rotation.toFloat()); if (mirror) postScale(-1f, 1f) }
        val transformed = if (matrix.isIdentity) bitmap else Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        val output = if (outputWidth > 0 && outputHeight > 0) fitted(transformed, outputWidth, outputHeight, 0, false) else transformed
        val file = File.createTempFile("relocation-simulated-", ".jpg", context.cacheDir)
        try {
            file.outputStream().use { check(output.compress(Bitmap.CompressFormat.JPEG, 95, it)) }
            CaptureMetadataWriter.write(file, time, output.width, output.height, originalDate, video)
            return file.readBytes()
        } finally {
            if (output !== transformed) output.recycle()
            if (transformed !== bitmap) transformed.recycle()
            bitmap.recycle(); file.delete()
        }
    }
    companion object {
        /** Camera1 auxiliary postview, derived only from the captured simulated JPEG. */
        fun postview(jpeg: ByteArray, width: Int, height: Int): ByteArray {
            require(width > 0 && height > 0 && width % 2 == 0 && height % 2 == 0 && width.toLong() * height <= 4_000_000)
            val decoded = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size) ?: error("Invalid simulated JPEG")
            try {
                val fitted = fitted(decoded, width, height, 0, false)
                return try { nv21(fitted) } finally { fitted.recycle() }
            } finally { decoded.recycle() }
        }
        fun fitted(source: Bitmap, width: Int, height: Int, rotation: Int, mirror: Boolean): Bitmap {
            require(width > 0 && height > 0 && width.toLong() * height <= 8_000_000)
            val result = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(result)
            val rotated = rotation % 180 != 0
            val sw = if (rotated) source.height else source.width
            val sh = if (rotated) source.width else source.height
            val scale = maxOf(width.toFloat() / sw, height.toFloat() / sh)
            canvas.translate(width / 2f, height / 2f)
            if (mirror) canvas.scale(-1f, 1f)
            canvas.rotate(rotation.toFloat()); canvas.scale(scale, scale)
            canvas.drawBitmap(source, -source.width / 2f, -source.height / 2f, Paint(Paint.FILTER_BITMAP_FLAG))
            return result
        }
        fun nv21(bitmap: Bitmap): ByteArray {
            val width = bitmap.width; val height = bitmap.height
            require(width % 2 == 0 && height % 2 == 0)
            val pixels = IntArray(width * height)
            bitmap.getPixels(pixels, 0, width, 0, 0, width, height)
            val bytes = ByteArray(width * height * 3 / 2)
            var uv = width * height
            for (y in 0 until height) for (x in 0 until width) {
                val rgb = pixels[y * width + x]
                val r = Color.red(rgb); val g = Color.green(rgb); val b = Color.blue(rgb)
                bytes[y * width + x] = (((66*r + 129*g + 25*b + 128) shr 8) + 16).coerceIn(0,255).toByte()
                if (y % 2 == 0 && x % 2 == 0) {
                    bytes[uv++] = (((112*r - 94*g - 18*b + 128) shr 8) + 128).coerceIn(0,255).toByte()
                    bytes[uv++] = (((-38*r - 74*g + 112*b + 128) shr 8) + 128).coerceIn(0,255).toByte()
                }
            }
            return bytes
        }
    }
}
