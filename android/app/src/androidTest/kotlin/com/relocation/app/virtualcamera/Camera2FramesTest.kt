package com.relocation.app.virtualcamera

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ImageFormat
import android.net.Uri
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.relocation.app.virtualcamera.hook.Camera2FramePlanes
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.time.ZonedDateTime

@RunWith(AndroidJUnit4::class)
class Camera2FramesTest {
    @Test fun yuvPlanesHaveSelectedPixelsDirectBuffersAndIndependentPositions() {
        val bitmap = Bitmap.createBitmap(8,4,Bitmap.Config.ARGB_8888).apply { eraseColor(Color.RED) }
        try {
            val frame = Camera2FramePlanes.yuv(bitmap,8,4,0,false)
            assertEquals(ImageFormat.YUV_420_888,frame.format)
            assertEquals(listOf(8,4,4),frame.rowStrides)
            assertEquals(listOf(32,8,8),frame.bytes.map { it.size })
            assertEquals(82,frame.buffer(0).get().toInt() and 255)
            assertEquals(90,frame.buffer(1).get().toInt() and 255)
            assertEquals(240,frame.buffer(2).get().toInt() and 255)
            val first = frame.buffer(0)
            assertTrue(first.isDirect); assertTrue(first.isReadOnly)
            first.position(12)
            assertEquals(0,frame.buffer(0).position())
        } finally { bitmap.recycle() }
    }
    @Test fun yuvRotationAndMirrorPreservePlaneGeometryAndRejectUnsafeSizes() {
        val bitmap = Bitmap.createBitmap(8,4,Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.BLACK)
            for (y in 0 until 4) for (x in 0 until 4) setPixel(x,y,Color.WHITE)
        }
        try {
            val normal = Camera2FramePlanes.yuv(bitmap,8,4,0,false)
            val mirror = Camera2FramePlanes.yuv(bitmap,8,4,0,true)
            assertTrue((normal.bytes[0][0].toInt() and 255) > (mirror.bytes[0][0].toInt() and 255))
            val rotated = Camera2FramePlanes.yuv(bitmap,4,8,90,false)
            assertEquals(4,rotated.width); assertEquals(8,rotated.height)
            assertEquals(32,rotated.bytes[0].size)
            for ((w,h) in listOf(3 to 4, 4 to 3, 0 to 4, 4000 to 4000)) {
                try { Camera2FramePlanes.yuv(bitmap,w,h,0,false); fail("Unsafe dimensions accepted") }
                catch (_: IllegalArgumentException) {}
            }
        } finally { bitmap.recycle() }
    }
    @Test fun receivedJpegPublishesExactBytesAndCaptureEventMetadata() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val bitmap = Bitmap.createBitmap(32,24,Bitmap.Config.ARGB_8888).apply { eraseColor(Color.CYAN) }
        val file = File.createTempFile("camera2-publish-test", ".jpg",context.cacheDir)
        var uri: Uri? = null
        try {
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG,95,it) }
            val captured = ZonedDateTime.parse("2026-10-18T14:35:42+05:00")
            CaptureMetadataWriter.write(file,captured,32,24,"2020:01:02 03:04:05",false)
            val bytes = file.readBytes()
            val planes = Camera2FramePlanes.jpeg(bytes)
            assertEquals(32,planes.width); assertEquals(24,planes.height)
            uri = Uri.parse(GeneratedJpegPublisher.publish(context,bytes))
            val saved = context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
            assertArrayEquals(bytes,saved)
            val metadata = ExifInterface(saved.inputStream())
            assertEquals("+05:00",metadata.getAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL))
            assertEquals(captured.toInstant().toEpochMilli(),metadata.dateTimeOriginal)
            assertTrue(metadata.getAttribute(ExifInterface.TAG_IMAGE_DESCRIPTION)!!.contains("2020:01:02 03:04:05"))
            context.contentResolver.query(uri,arrayOf(MediaStore.Images.Media.DATE_TAKEN),null,null,null)!!.use {
                assertTrue(it.moveToFirst()); assertEquals(captured.toInstant().toEpochMilli(),it.getLong(0))
            }
        } finally {
            uri?.let { context.contentResolver.delete(it,null,null) }
            bitmap.recycle(); file.delete()
        }
    }
    @Test fun publisherRejectsJpegWithNoCaptureTimestamp() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val bitmap = Bitmap.createBitmap(8,8,Bitmap.Config.ARGB_8888)
        val file = File.createTempFile("camera2-no-time", ".jpg",context.cacheDir)
        try {
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG,90,it) }
            ExifInterface(file).apply { setAttribute(ExifInterface.TAG_SOFTWARE,"Relocation simulated"); saveAttributes() }
            try { GeneratedJpegPublisher.publish(context,file.readBytes()); fail("Missing timestamp accepted") }
            catch (_: IllegalArgumentException) {}
            try { Camera2FramePlanes.jpeg(byteArrayOf(1,2,3)); fail("Invalid JPEG accepted") }
            catch (_: IllegalArgumentException) {}
        } finally { bitmap.recycle(); file.delete() }
    }
}
