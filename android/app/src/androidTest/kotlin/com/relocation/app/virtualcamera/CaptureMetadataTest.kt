package com.relocation.app.virtualcamera

import android.graphics.Bitmap
import androidx.exifinterface.media.ExifInterface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.time.ZonedDateTime

@RunWith(AndroidJUnit4::class)
class CaptureMetadataTest {
    @Test fun captureTimeAndProvenanceSurviveJpegRoundTrip() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File.createTempFile("metadata-test", ".jpg", context.cacheDir)
        val bitmap = Bitmap.createBitmap(32, 24, Bitmap.Config.ARGB_8888)
        try {
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
            val time = ZonedDateTime.parse("2026-10-16T14:35:42+05:00")
            CaptureMetadataWriter.write(file, time, 32, 24, "2020:01:02 03:04:05", false)
            val metadata = ExifInterface(file)
            assertEquals("2026:10:16 14:35:42", metadata.getAttribute(ExifInterface.TAG_DATETIME))
            assertEquals("2026:10:16 14:35:42", metadata.getAttribute(ExifInterface.TAG_DATETIME_DIGITIZED))
            assertEquals("+05:00", metadata.getAttribute(ExifInterface.TAG_OFFSET_TIME))
            assertEquals("2026:10:16 14:35:42", metadata.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL))
            assertEquals("+05:00", metadata.getAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL))
            assertTrue(metadata.getAttribute(ExifInterface.TAG_IMAGE_DESCRIPTION)!!.contains("original capture=2020:01:02 03:04:05"))
            assertTrue(metadata.getAttribute(ExifInterface.TAG_SOFTWARE)!!.contains("simulated"))
            assertEquals(32, metadata.getAttributeInt(ExifInterface.TAG_IMAGE_WIDTH, 0))
            assertNull(metadata.getAttribute(ExifInterface.TAG_GPS_LATITUDE))
        } finally { bitmap.recycle(); file.delete() }
    }
    @Test fun utcOffsetIsExifFormattedAndUnknownOriginIsNotInvented() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File.createTempFile("metadata-utc", ".jpg", context.cacheDir)
        val bitmap = Bitmap.createBitmap(20, 10, Bitmap.Config.ARGB_8888)
        try {
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
            CaptureMetadataWriter.write(file, ZonedDateTime.parse("2026-10-16T09:35:42Z"), 20, 10, null, true)
            val metadata = ExifInterface(file)
            assertEquals("+00:00", metadata.getAttribute(ExifInterface.TAG_OFFSET_TIME))
            assertTrue(metadata.getAttribute(ExifInterface.TAG_IMAGE_DESCRIPTION)!!.contains("original capture=unknown"))
            assertTrue(metadata.getAttribute(ExifInterface.TAG_IMAGE_DESCRIPTION)!!.contains("source=video"))
        } finally { bitmap.recycle(); file.delete() }
    }
}

@RunWith(AndroidJUnit4::class)
class VirtualFrameProviderTest {
    @Test fun largeImageIsBoundedAndExifRotationApplied() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File.createTempFile("frame-large", ".jpg", context.cacheDir)
        val bitmap = Bitmap.createBitmap(4000, 2000, Bitmap.Config.ARGB_8888)
        try {
            bitmap.eraseColor(android.graphics.Color.MAGENTA)
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
            ExifInterface(file).apply {
                setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_ROTATE_90.toString()); saveAttributes()
            }
            val frame = VirtualFrameProvider.frame(file, false, 0)
            try {
                assertTrue(frame.width < frame.height)
                assertTrue(maxOf(frame.width, frame.height) <= 1920)
                assertTrue(android.graphics.Color.red(frame.getPixel(frame.width / 2, frame.height / 2)) > 240)
            } finally { frame.recycle() }
        } finally { bitmap.recycle(); file.delete() }
    }
    @Test fun corruptImageAndVideoFailCleanly() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File.createTempFile("frame-bad", ".bin", context.cacheDir)
        file.writeText("not media")
        try {
            for (video in listOf(false, true)) {
                var failed = false
                try { VirtualFrameProvider.frame(file, video, 0).recycle() } catch (_: Exception) { failed = true }
                assertTrue("Corrupted media must fail validation", failed)
            }
        } finally { file.delete() }
    }
}

@RunWith(AndroidJUnit4::class)
class MediaSelectionTest {
    @Test fun importsPrivateCopyRestoresAndKeepsPreviousSelectionOnFailure() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = File(context.cacheDir, "selection-test-${System.nanoTime()}").apply { mkdirs() }
        val prefs = context.getSharedPreferences("selection-test", 0)
        prefs.edit().clear().commit()
        val manager = MediaSelectionManager(context, directory, prefs)
        val source = File(context.cacheDir, "selection-source.png")
        val bitmap = Bitmap.createBitmap(64, 48, Bitmap.Config.ARGB_8888)
        try {
            source.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            val original = source.readBytes()
            val imported = manager.importSource(android.net.Uri.fromFile(source), false)
            assertNotEquals(source.absolutePath, imported["path"])
            assertArrayEquals(original, source.readBytes())
            val restored = MediaSelectionManager(context, directory, prefs).restore()
            assertEquals(imported["path"], restored!!["path"])
            val bad = File(directory, "bad.bin").apply { writeText("bad") }
            var failed = false
            try { manager.importSource(android.net.Uri.fromFile(bad), false) } catch (_: Exception) { failed = true }
            assertTrue(failed)
            assertEquals(imported["path"], manager.restore()!!["path"])
            File(imported["path"] as String).delete()
            var missingFailed = false
            try { manager.restore() } catch (_: Exception) { missingFailed = true }
            assertTrue(missingFailed)
            manager.remove(); assertNull(manager.restore())
            assertTrue(source.exists())
        } finally { bitmap.recycle(); source.delete(); directory.deleteRecursively(); prefs.edit().clear().commit() }
    }
    @Test fun videoFramesFollowRequestedTimeAndImportPersistsThumbnail() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val directory = File(context.cacheDir, "video-test-${System.nanoTime()}").apply { mkdirs() }
        val source = File(directory, "source.mp4")
        val prefs = context.getSharedPreferences("video-selection-test", 0)
        prefs.edit().clear().commit()
        try {
            instrumentation.context.assets.open("frame-colors.mp4").use { input -> source.outputStream().use { input.copyTo(it) } }
            val first = VirtualFrameProvider.frame(source, true, 100)
            val second = VirtualFrameProvider.frame(source, true, 1500)
            try {
                assertTrue(android.graphics.Color.red(first.getPixel(30,20)) > 200)
                assertTrue(android.graphics.Color.blue(second.getPixel(30,20)) > 200)
            } finally { first.recycle(); second.recycle() }
            val manager = MediaSelectionManager(context, File(directory, "imports"), prefs)
            val selection = manager.importSource(android.net.Uri.fromFile(source), true)
            assertTrue(File("${selection["path"]}.preview.jpg").isFile)
            assertEquals(true, manager.restore()!!["video"])
        } finally { directory.deleteRecursively(); prefs.edit().clear().commit() }
    }
    @Test fun rootHintsNeverClaimExternalBackendActivation() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val detected = CameraCapabilityDetector(context).detect()
        assertEquals(detected["hookFrameworkActive"] == true, detected["externalAvailable"])
        assertEquals("Not requested / not verified", detected["Root access"])
    }
}

@RunWith(AndroidJUnit4::class)
class CaptureOutputTest {
    @Test fun imageCaptureExportsTransformedJpegWithEventMetadataAndUnchangedSource() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        if (android.os.Build.VERSION.SDK_INT < 29) return // requires explicitly granted legacy storage
        val source = File.createTempFile("capture-source", ".jpg", context.cacheDir)
        val bitmap = Bitmap.createBitmap(64, 48, Bitmap.Config.ARGB_8888)
        var output: android.net.Uri? = null
        try {
            bitmap.eraseColor(android.graphics.Color.GREEN)
            source.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
            ExifInterface(source).apply { setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, "2020:01:02 03:04:05"); saveAttributes() }
            val originalBytes = source.readBytes()
            val time = ZonedDateTime.parse("2026-10-16T14:35:42+05:00")
            output = android.net.Uri.parse(CaptureOutputProcessor(context).capture(source, false, 0, 90, true, time))
            context.contentResolver.openInputStream(output)!!.use {
                val exif = ExifInterface(it)
                assertEquals("2026:10:16 14:35:42", exif.getAttribute(ExifInterface.TAG_DATETIME))
                assertEquals("2026:10:16 14:35:42", exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL))
                assertTrue(exif.getAttribute(ExifInterface.TAG_IMAGE_DESCRIPTION)!!.contains("original capture=2020:01:02 03:04:05"))
                assertEquals(48, exif.getAttributeInt(ExifInterface.TAG_IMAGE_WIDTH, 0))
                assertEquals(64, exif.getAttributeInt(ExifInterface.TAG_IMAGE_LENGTH, 0))
            }
            assertArrayEquals(originalBytes, source.readBytes())
            context.contentResolver.query(output, arrayOf(android.provider.MediaStore.Images.Media.DATE_TAKEN, android.provider.MediaStore.Images.Media.IS_PENDING), null, null, null)!!.use {
                assertTrue(it.moveToFirst())
                val dateColumn = it.getColumnIndexOrThrow(android.provider.MediaStore.Images.Media.DATE_TAKEN)
                val pendingColumn = it.getColumnIndexOrThrow(android.provider.MediaStore.Images.Media.IS_PENDING)
                assertEquals("Columns: ${it.columnNames.joinToString()}; date null=${it.isNull(dateColumn)}", time.toInstant().toEpochMilli(), it.getLong(dateColumn))
                assertEquals(0, it.getInt(pendingColumn))
            }
        } finally { output?.let { context.contentResolver.delete(it, null, null) }; bitmap.recycle(); source.delete() }
    }
}

@RunWith(AndroidJUnit4::class)
class NativeCapabilityTest {
    @Test fun capabilityGatesNeverConfuseDiscoveryWithCameraCreation() {
        val old = NativeVirtualCameraBackend.Capability(33, false, false, false, null, 0)
        assertTrue(old.reason.contains("API 33"))
        val discoveryOnly = NativeVirtualCameraBackend.Capability(36, true, false, false, null, 2)
        assertEquals(false, discoveryOnly.asMap()["nativeSessionActive"])
        assertTrue(discoveryOnly.reason.contains("System API"))
        val noHardware = NativeVirtualCameraBackend.Capability(37, true, true, true, false, 1)
        assertTrue(noHardware.reason.contains("no native"))
        val roleAlone = NativeVirtualCameraBackend.Capability(37, true, true, true, true, 1)
        assertEquals(false, roleAlone.asMap()["nativeSessionActive"])
        assertEquals(false, roleAlone.asMap()["nativeCreationApiAvailable"])
    }
    @Test fun actualDeviceProbeIsSafeAndFallsBackWithoutRoot() {
        val capability = NativeVirtualCameraBackend(InstrumentationRegistry.getInstrumentation().targetContext).detect()
        assertEquals(android.os.Build.VERSION.SDK_INT, capability.sdk)
        assertEquals(false, capability.asMap()["nativeSessionActive"])
        assertTrue(capability.reason.contains("internal simulation"))
    }
}

@RunWith(AndroidJUnit4::class)
class FrameProcessingServiceTest {
    @Test fun boundServiceProcessesExplicitCaptureAndReportsDecodeErrors() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        if (android.os.Build.VERSION.SDK_INT < 29) return
        val source = File.createTempFile("service-source", ".jpg", context.cacheDir)
        val bitmap = Bitmap.createBitmap(32, 24, Bitmap.Config.ARGB_8888)
        val connected = java.util.concurrent.CountDownLatch(1)
        val completed = java.util.concurrent.CountDownLatch(1)
        val outcome = java.util.concurrent.atomic.AtomicReference<Result<String>>()
        var binder: FrameProcessingService.LocalBinder? = null
        val connection = object : android.content.ServiceConnection {
            override fun onServiceConnected(name: android.content.ComponentName?, service: android.os.IBinder?) {
                binder = service as FrameProcessingService.LocalBinder
                connected.countDown()
            }
            override fun onServiceDisconnected(name: android.content.ComponentName?) { binder = null }
        }
        var bound = false
        var output: android.net.Uri? = null
        try {
            source.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
            bound = context.bindService(android.content.Intent(context, FrameProcessingService::class.java), connection, android.content.Context.BIND_AUTO_CREATE)
            assertTrue(bound)
            assertTrue(connected.await(10, java.util.concurrent.TimeUnit.SECONDS))
            binder!!.capture(source, false, 0, 0, false, ZonedDateTime.now()) { outcome.set(it); completed.countDown() }
            assertTrue(completed.await(15, java.util.concurrent.TimeUnit.SECONDS))
            output = android.net.Uri.parse(outcome.get().getOrThrow())
            context.contentResolver.openInputStream(output)!!.use { assertTrue(ExifInterface(it).getAttribute(ExifInterface.TAG_SOFTWARE)!!.contains("simulated")) }
            source.writeText("invalid media")
            val failed = java.util.concurrent.CountDownLatch(1)
            binder!!.capture(source, false, 0, 0, false, ZonedDateTime.now()) { outcome.set(it); failed.countDown() }
            assertTrue(failed.await(10, java.util.concurrent.TimeUnit.SECONDS))
            assertTrue(outcome.get().isFailure)
        } finally {
            if (bound) context.unbindService(connection)
            output?.let { context.contentResolver.delete(it, null, null) }
            bitmap.recycle(); source.delete()
        }
    }
}


@RunWith(AndroidJUnit4::class)
class TargetAppCatalogTest {
    @Test fun nativeCatalogReturnsUniqueLaunchablePackagesWithoutSelf() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val entries = TargetAppCatalog(context).list()
        val packages = entries.map { it["package"]!! }
        assertEquals(packages.size, packages.distinct().size)
        assertFalse(packages.contains(context.packageName))
        assertTrue(entries.all { !it["label"].isNullOrBlank() && it["package"]!!.contains(".") })
        // Do not require social apps to be installed and do not launch targets.
    }
}


@RunWith(AndroidJUnit4::class)
class CameraRuntimeDiagnosticsTest {
    @Test fun reportsOnlyCurrentRuntimeWithoutClaimingPreviewOrReplacement() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val info = CameraRuntimeDiagnostics(context).inspect()
        assertEquals(android.os.Build.VERSION.SDK_INT, info["Runtime API"])
        assertTrue((info["External replacement"] as String).contains("Camera1"))
        assertTrue((info["Runtime scope"] as String).contains("does not prove"))
        if (info["runtimeCameraChecked"] == true) {
            assertTrue((info["runtimeCameraCount"] as Int) >= 0)
        } else {
            assertFalse(info.containsKey("runtimeCameraCount"))
        }
        assertFalse(info.containsKey("nativeSessionActive"))
    }
}


@RunWith(AndroidJUnit4::class)
class EmbeddedHookSecurityTest {
    @Test fun providerRequiresRealUidOwnershipAndExplicitTargetSelection() {
        val owner = "com.relocation.app"
        val target = "com.example.camera"
        val selected = setOf(target)
        val access = com.relocation.app.virtualcamera.hook.HookConfigProvider.Companion
        assertTrue(access.authorized(setOf(target), target, selected, owner))
        assertFalse(access.authorized(setOf("com.other.app"), target, selected, owner))
        assertFalse(access.authorized(setOf(target), target, emptySet(), owner))
        assertFalse(access.authorized(setOf(target), null, selected, owner))
        assertTrue(access.authorized(setOf(owner), owner, emptySet(), owner))
    }
    @Test fun previewConversionHasNv21ChromaAndRotationDimensions() {
        val source = Bitmap.createBitmap(4, 2, Bitmap.Config.ARGB_8888)
        source.eraseColor(android.graphics.Color.RED)
        val rotated = com.relocation.app.virtualcamera.hook.HookMedia.fitted(source, 2, 4, 90, true)
        try {
            assertEquals(2, rotated.width); assertEquals(4, rotated.height)
            val nv21 = com.relocation.app.virtualcamera.hook.HookMedia.nv21(rotated)
            assertEquals(12, nv21.size)
            assertEquals(82, nv21[0].toInt() and 255)
            assertEquals(240, nv21[8].toInt() and 255)
            assertEquals(90, nv21[9].toInt() and 255)
        } finally { rotated.recycle(); source.recycle() }
    }
    @Test fun jpegPostviewUsesSelectedPixelsAndRejectsUnsafeDimensions() {
        val source = Bitmap.createBitmap(12, 8, Bitmap.Config.ARGB_8888)
        val bytes = java.io.ByteArrayOutputStream()
        try {
            source.eraseColor(android.graphics.Color.RED)
            assertTrue(source.compress(Bitmap.CompressFormat.JPEG, 95, bytes))
            val postview = com.relocation.app.virtualcamera.hook.HookMedia.postview(bytes.toByteArray(), 4, 2)
            assertEquals(12, postview.size)
            assertTrue((postview[0].toInt() and 255) in 79..85)
            assertTrue((postview[8].toInt() and 255) > 230)
            try {
                com.relocation.app.virtualcamera.hook.HookMedia.postview(bytes.toByteArray(), 4000, 4000)
                fail("Oversized postview accepted")
            } catch (_: IllegalArgumentException) { }
            try {
                com.relocation.app.virtualcamera.hook.HookMedia.postview(bytes.toByteArray(), 3, 3)
                fail("Odd NV21 dimensions accepted")
            } catch (_: IllegalArgumentException) { }
        } finally { source.recycle() }
    }
    @Test fun developerResetRequiresConsentAndAnOnToOffTransition() {
        val policy = com.relocation.app.DeveloperModeResetPolicy.Companion
        assertTrue(policy.shouldReset(true, false, true))
        assertFalse(policy.shouldReset(true, false, false))
        assertFalse(policy.shouldReset(false, false, true))
        assertFalse(policy.shouldReset(false, true, true))
        assertFalse(policy.shouldReset(true, true, true))
    }
}
