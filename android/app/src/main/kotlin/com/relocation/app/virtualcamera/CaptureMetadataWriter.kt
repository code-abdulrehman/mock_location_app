package com.relocation.app.virtualcamera

import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

object CaptureMetadataWriter {
    fun write(file: File, time: ZonedDateTime, width: Int, height: Int, original: String?, video: Boolean) {
        val exif = ExifInterface(file)
        val date = time.format(DateTimeFormatter.ofPattern("yyyy:MM:dd HH:mm:ss", java.util.Locale.US))
        exif.setAttribute(ExifInterface.TAG_DATETIME, date)
        exif.setAttribute(ExifInterface.TAG_DATETIME_DIGITIZED, date)
        val offset = time.format(DateTimeFormatter.ofPattern("xxx"))
        exif.setAttribute(ExifInterface.TAG_OFFSET_TIME, offset)
        exif.setAttribute(ExifInterface.TAG_OFFSET_TIME_DIGITIZED, offset)
        exif.setAttribute(ExifInterface.TAG_SOFTWARE, "Relocation Virtual Camera (simulated media)")
        exif.setAttribute(ExifInterface.TAG_IMAGE_DESCRIPTION, "Virtual/simulated capture; source=${if (video) "video" else "image"}; original capture=${original ?: "unknown"}")
        exif.setAttribute(ExifInterface.TAG_USER_COMMENT, "Generated from user-selected media; not a physical camera photograph")
        // These describe creation of this explicitly simulated output, not the physical source.
        // MediaStore derives DATE_TAKEN from this paired date/offset. Source date stays in provenance above.
        exif.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, date)
        exif.setAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL, offset)
        val milliseconds = String.format(java.util.Locale.US, "%03d", time.nano / 1_000_000)
        exif.setAttribute(ExifInterface.TAG_SUBSEC_TIME, milliseconds)
        exif.setAttribute(ExifInterface.TAG_SUBSEC_TIME_ORIGINAL, milliseconds)
        exif.setAttribute(ExifInterface.TAG_SUBSEC_TIME_DIGITIZED, milliseconds)
        exif.setAttribute(ExifInterface.TAG_IMAGE_WIDTH, width.toString())
        exif.setAttribute(ExifInterface.TAG_IMAGE_LENGTH, height.toString())
        exif.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
        exif.saveAttributes()
    }
}

