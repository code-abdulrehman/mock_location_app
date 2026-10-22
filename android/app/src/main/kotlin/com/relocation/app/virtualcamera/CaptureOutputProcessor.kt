package com.relocation.app.virtualcamera

import android.content.Context
import android.content.ContentValues
import android.graphics.Bitmap
import android.graphics.Matrix
import android.os.Build
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.time.ZonedDateTime
import java.util.UUID

/** Generates and publishes a new simulated JPEG; never writes to the source. */
internal class CaptureOutputProcessor(private val context: Context) {
    fun capture(source: File, video: Boolean, positionMs: Long, rotation: Int, mirror: Boolean, time: ZonedDateTime): String {
        var bitmap = VirtualFrameProvider.frame(source, video, positionMs)
        val matrix = Matrix().apply {
            postRotate(rotation.toFloat())
            if (mirror) postScale(-1f, 1f)
        }
        if (!matrix.isIdentity) {
            val transformed = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (transformed !== bitmap) bitmap.recycle()
            bitmap = transformed
        }
        val output = File(context.cacheDir, "virtual-${UUID.randomUUID()}.jpg")
        try {
            output.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 94, it)) }
            val originalDate = if (!video) ExifInterface(source).getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL) else null
            CaptureMetadataWriter.write(output, time, bitmap.width, bitmap.height, originalDate, video)
            output.setLastModified(time.toInstant().toEpochMilli())
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, "Relocation_simulated_${time.toInstant().toEpochMilli()}.jpg")
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                put(MediaStore.Images.Media.DATE_TAKEN, time.toInstant().toEpochMilli())
                put(MediaStore.Images.Media.DATE_ADDED, time.toEpochSecond())
                put(MediaStore.Images.Media.DATE_MODIFIED, time.toEpochSecond())
                if (Build.VERSION.SDK_INT >= 29) {
                    put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Relocation")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: error("Gallery export failed")
            try {
                resolver.openOutputStream(uri)?.use { out -> output.inputStream().use { it.copyTo(out) } } ?: error("Export stream unavailable")
                if (Build.VERSION.SDK_INT >= 29) resolver.update(uri, ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                    put(MediaStore.Images.Media.DATE_TAKEN, time.toInstant().toEpochMilli())
                }, null, null)

            } catch (e: Exception) { resolver.delete(uri, null, null); throw e }
            return uri.toString()
        } finally { bitmap.recycle(); output.delete() }
    }
}
