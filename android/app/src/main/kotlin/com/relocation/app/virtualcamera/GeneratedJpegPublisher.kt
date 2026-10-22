package com.relocation.app.virtualcamera

import android.content.ContentValues
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Build
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface

/** Publishes the received simulated JPEG unchanged, rather than regenerating its source. */
internal object GeneratedJpegPublisher {
    fun publish(context: Context, jpeg: ByteArray): String {
        require(jpeg.size in 1..32_000_000)
        val exif = ExifInterface(jpeg.inputStream())
        require(exif.getAttribute(ExifInterface.TAG_SOFTWARE)?.contains("simulated") == true)
        val time = requireNotNull(exif.dateTimeOriginal) { "Capture timestamp missing" }
        require(time >= 0)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0)
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "Relocation_Camera2_${time}_${java.util.UUID.randomUUID()}.jpg")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.DATE_TAKEN, time)
            put(MediaStore.Images.Media.DATE_ADDED, time/1000)
            put(MediaStore.Images.Media.DATE_MODIFIED, time/1000)
            put(MediaStore.Images.Media.WIDTH, bounds.outWidth)
            put(MediaStore.Images.Media.HEIGHT, bounds.outHeight)
            if (Build.VERSION.SDK_INT >= 29) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Relocation")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: error("Gallery insert failed")
        try {
            resolver.openOutputStream(uri)?.use { it.write(jpeg) } ?: error("Gallery stream unavailable")
            if (Build.VERSION.SDK_INT >= 29) resolver.update(uri, ContentValues().apply {
                put(MediaStore.Images.Media.IS_PENDING, 0)
                put(MediaStore.Images.Media.DATE_TAKEN, time)
            }, null, null)
            return uri.toString()
        } catch (failure: Exception) { resolver.delete(uri, null, null); throw failure }
    }
}
