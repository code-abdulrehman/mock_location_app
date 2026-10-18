package com.relocation.app

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL_NAME = "com.example.location_override/location"
        private const val GALLERY_CHANNEL = "com.relocation.app/gallery"
        private const val LOCATION_TIMEOUT_MS = 10_000L
        private const val ARRIVAL_CHANNEL_ID = "arrival_channel"
        private const val ARRIVAL_NOTIFICATION_ID = 2001
        private const val GALLERY_DIR = "LocationStamp"
        private const val JPEG_QUALITY = 95
    }

    /** A fully populated fix from Dart (spec §9). */
    private data class MockFix(
        val latitude: Double,
        val longitude: Double,
        val speedMetersPerSecond: Float,
        val bearingDegrees: Float,
        val altitudeMeters: Double,
        val accuracyMeters: Float
    )

    private lateinit var virtualCamera: com.relocation.app.virtualcamera.VirtualCameraBridge

    private val mainHandler = Handler(Looper.getMainLooper())
    private val backgroundExecutor = Executors.newSingleThreadExecutor()
    private val locationRequestInFlight = AtomicBoolean(false)

    private var pendingLocationResult: MethodChannel.Result? = null
    private var pendingLocationRealOnly = false
    private var pendingTimeout: Runnable? = null
    private var pendingSingleUpdateListener: LocationListener? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DeveloperModeResetPolicy.get(this)
        virtualCamera = com.relocation.app.virtualcamera.VirtualCameraBridge(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.relocation.app/virtual_camera")
            .setMethodCallHandler(virtualCamera::handle)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "developerResetStatus" -> result.success(mapOf(
                        "enabled" to DeveloperModeResetPolicy.get(this).enabled(),
                        "monitorAvailable" to DeveloperModeResetPolicy.get(this).monitorAvailable,
                        "pending" to DeveloperModeResetPolicy.get(this).pending()))
                    "setDeveloperReset" -> {
                        try {
                            DeveloperModeResetPolicy.get(this).setEnabled(call.argument<Boolean>("enabled") == true)
                            result.success(null)
                        } catch (_: RuntimeException) {
                            result.error("POLICY_UNAVAILABLE", "Cannot monitor Developer Options in this Android instance", null)
                        }
                    }
                    "acknowledgeDeveloperReset" -> { DeveloperModeResetPolicy.get(this).acknowledge(); result.success(null) }
                    "getCurrentLocation" -> getCurrentLocation(result)
                    "getRealLocation" -> getCurrentLocation(result, realOnly = true)
                    "startMockLocation" -> {
                        val fix = readFix(call.arguments, result) ?: return@setMethodCallHandler
                        startMockLocation(fix, result)
                    }
                    "updateMockLocation" -> {
                        val fix = readFix(call.arguments, result) ?: return@setMethodCallHandler
                        updateMockLocation(fix, result)
                    }
                    "stopMockLocation" -> stopMockLocation(result)
                    "setLocationUpdateInterval" -> setLocationUpdateInterval(call, result)
                    "showArrivalNotification" -> showArrivalNotification(call, result)
                    "getMockLocationStatus" ->
                        result.success(MockLocationManager.getInstance(this).isRunning)
                    "isMockLocationAppSelected" ->
                        result.success(MockLocationManager.isMockLocationAppSelected(this))
                    "openDeveloperSettings" -> openDeveloperSettings(result)
                    "reverseGeocode" -> reverseGeocode(call, result)
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GALLERY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveJpeg" -> saveJpegToGallery(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (::virtualCamera.isInitialized && virtualCamera.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        if (::virtualCamera.isInitialized) virtualCamera.close()
        cancelPendingLocationRequest()
        backgroundExecutor.shutdown()
        super.onDestroy()
    }

    // ------------------------------------------------------------- mock control

    private fun startMockLocation(fix: MockFix, result: MethodChannel.Result) {
        if (DeveloperModeResetPolicy.get(this).pending()) {
            result.error("DEVELOPER_RESET_PENDING", "Developer Options turned off; location reset is pending.", null)
            return
        }
        if (!hasLocationPermission()) {
            result.error(
                "PERMISSION_DENIED",
                "Location permission is not granted. Enable it in system settings.",
                null
            )
            return
        }
        if (!MockLocationManager.isMockLocationAppSelected(this)) {
            result.error(
                "MOCK_APP_NOT_SELECTED",
                "This app is not selected as the location override app. " +
                    "Go to Developer Options -> pick this app as the " +
                    "location override app.",
                null
            )
            return
        }

        val manager = MockLocationManager.getInstance(this)
        try {
            manager.start(
                fix.latitude,
                fix.longitude,
                fix.speedMetersPerSecond,
                fix.bearingDegrees,
                fix.altitudeMeters
            )
        } catch (e: SecurityException) {
            result.error(
                "MOCK_APP_NOT_SELECTED",
                e.message
                    ?: "Android rejected the override. Select this app as the location override app.",
                null
            )
            return
        } catch (e: IllegalArgumentException) {
            result.error("INVALID_ARGUMENT", e.message ?: "Invalid coordinates", null)
            return
        }

        try {
            MockLocationService.start(this, fix.latitude, fix.longitude)
        } catch (e: Exception) {
            manager.stop()
            result.error(
                "SERVICE_ERROR",
                e.message ?: "Unable to start the relocation service",
                null
            )
            return
        }

        result.success(true)
    }

    private fun updateMockLocation(fix: MockFix, result: MethodChannel.Result) {
        val manager = MockLocationManager.getInstance(this)
        if (!manager.isRunning) {
            // Service died or was never started: fall back to a full start.
            startMockLocation(fix, result)
            return
        }

        try {
            manager.update(
                fix.latitude,
                fix.longitude,
                fix.speedMetersPerSecond,
                fix.bearingDegrees,
                fix.altitudeMeters
            )
            MockLocationService.start(this, fix.latitude, fix.longitude)
        } catch (e: SecurityException) {
            result.error("MOCK_APP_NOT_SELECTED", e.message ?: "Location override denied", null)
            return
        } catch (e: IllegalArgumentException) {
            result.error("INVALID_ARGUMENT", e.message ?: "Invalid coordinates", null)
            return
        } catch (e: Exception) {
            result.error(
                "SERVICE_ERROR",
                e.message ?: "Unable to update the location",
                null
            )
            return
        }

        result.success(true)
    }

    private fun stopMockLocation(result: MethodChannel.Result) {
        try {
            MockLocationService.stop(this)
            MockLocationManager.getInstance(this).stop()
            result.success(true)
        } catch (e: Exception) {
            result.error("SERVICE_ERROR", e.message ?: "Unable to stop relocation", null)
        }
    }

    /** Live publish interval change (spec §10): no session restart. */
    private fun setLocationUpdateInterval(call: MethodCall, result: MethodChannel.Result) {
        val milliseconds = (call.argument<Number>("milliseconds"))?.toLong()
        if (milliseconds == null) {
            result.error("INVALID_ARGUMENT", "milliseconds is required", null)
            return
        }
        try {
            MockLocationManager.getInstance(this).setInterval(milliseconds)
            result.success(true)
        } catch (e: Exception) {
            result.error("SERVICE_ERROR", e.message ?: "Unable to set interval", null)
        }
    }

    /** Local notification for autopilot arrival (spec §12). */
    private fun showArrivalNotification(call: MethodCall, result: MethodChannel.Result) {
        val title = call.argument<String>("title") ?: "Destination reached"
        val body = call.argument<String>("body") ?: ""

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                result.error(
                    "PERMISSION_DENIED",
                    "POST_NOTIFICATIONS permission is not granted",
                    null
                )
                return
            }

            val notificationManager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                ARRIVAL_CHANNEL_ID,
                "Destination arrival",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Shown when the autopilot reaches its destination"
            }
            notificationManager.createNotificationChannel(channel)

            // Tapping the notification opens (or resumes) the app.
            val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
                ?.apply { addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP) }
            val contentIntent = PendingIntent.getActivity(
                this,
                0,
                launchIntent ?: Intent(),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val notification = android.app.Notification.Builder(this, ARRIVAL_CHANNEL_ID)
                .setContentTitle(title)
                .setContentText(body)
                .setSmallIcon(android.R.drawable.ic_menu_directions)
                .setContentIntent(contentIntent)
                .setAutoCancel(true)
                .build()
            notificationManager.notify(ARRIVAL_NOTIFICATION_ID, notification)
            result.success(true)
        } catch (e: Exception) {
            result.error("SERVICE_ERROR", e.message ?: "Unable to show notification", null)
        }
    }

    // ------------------------------------------------------------- current fix

    private fun getCurrentLocation(result: MethodChannel.Result, realOnly: Boolean = false) {
        if (!hasLocationPermission()) {
            result.error(
                "PERMISSION_DENIED",
                "Location permission is not granted.",
                null
            )
            return
        }

        val locationManager = getSystemService(LocationManager::class.java)
        lastKnownLocation(locationManager, realOnly)?.let {
            result.success(locationToMap(it))
            return
        }

        if (locationRequestInFlight.get()) {
            result.error("BUSY", "A location request is already in progress.", null)
            return
        }

        val provider = bestEnabledProvider(locationManager)
        if (provider == null) {
            result.error(
                "LOCATION_UNAVAILABLE",
                "No location provider is enabled. Turn on GPS.",
                null
            )
            return
        }

        locationRequestInFlight.set(true)
        pendingLocationResult = result
        pendingLocationRealOnly = realOnly

        val timeout = Runnable { finishLocationRequest(null) }
        pendingTimeout = timeout
        mainHandler.postDelayed(timeout, LOCATION_TIMEOUT_MS)

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                locationManager.getCurrentLocation(
                    provider,
                    null,
                    ContextCompat.getMainExecutor(this)
                ) { location ->
                    finishLocationRequest(location)
                }
            } else {
                val listener = object : LocationListener {
                    override fun onLocationChanged(location: Location) {
                        finishLocationRequest(location)
                    }

                    // Explicit overrides keep the listener usable on API 26-29,
                    // where these methods were still abstract.
                    override fun onProviderEnabled(providerName: String) = Unit

                    override fun onProviderDisabled(providerName: String) = Unit

                    override fun onStatusChanged(
                        providerName: String?,
                        status: Int,
                        extras: Bundle?
                    ) = Unit
                }
                pendingSingleUpdateListener = listener
                @Suppress("DEPRECATION")
                locationManager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
            }
        } catch (e: SecurityException) {
            // The request never started, so reply exactly once.
            if (locationRequestInFlight.compareAndSet(true, false)) {
                clearTimeoutAndListener()
                pendingLocationResult = null
                result.error(
                    "PERMISSION_DENIED",
                    e.message ?: "Location permission denied",
                    null
                )
            }
        }
    }

    private fun finishLocationRequest(location: Location?) {
        if (pendingLocationRealOnly && location != null && isMockFix(location)) return
        if (!locationRequestInFlight.compareAndSet(true, false)) return
        val realOnly = pendingLocationRealOnly
        pendingLocationRealOnly = false

        clearTimeoutAndListener()
        val result = pendingLocationResult ?: return
        pendingLocationResult = null

        val resolved = location ?: lastKnownLocation(getSystemService(LocationManager::class.java), realOnly)
        if (resolved != null) {
            result.success(locationToMap(resolved))
        } else {
            result.error(
                "LOCATION_UNAVAILABLE",
                "No location fix available yet.",
                null
            )
        }
    }

    private fun clearTimeoutAndListener() {
        pendingTimeout?.let { mainHandler.removeCallbacks(it) }
        pendingTimeout = null

        pendingSingleUpdateListener?.let { listener ->
            try {
                getSystemService(LocationManager::class.java).removeUpdates(listener)
            } catch (ignored: Exception) {
                // Nothing to clean up.
            }
        }
        pendingSingleUpdateListener = null
    }

    private fun cancelPendingLocationRequest() {
        if (!locationRequestInFlight.compareAndSet(true, false)) return
        clearTimeoutAndListener()
        pendingLocationResult?.error(
            "LOCATION_UNAVAILABLE",
            "Location request cancelled.",
            null
        )
        pendingLocationResult = null
    }

    private fun isMockFix(location: Location): Boolean = if (Build.VERSION.SDK_INT >= 31) location.isMock
        else { @Suppress("DEPRECATION") location.isFromMockProvider }

    private fun lastKnownLocation(locationManager: LocationManager, realOnly: Boolean = false): Location? {
        var newest: Location? = null
        for (provider in locationManager.allProviders) {
            val candidate = try {
                locationManager.getLastKnownLocation(provider)
            } catch (e: SecurityException) {
                null
            } ?: continue
            if (realOnly) {
                val age = android.os.SystemClock.elapsedRealtimeNanos() - candidate.elapsedRealtimeNanos
                if (isMockFix(candidate) || age !in 0..120_000_000_000L) continue
            }
            if (newest == null || candidate.time > newest.time) {
                newest = candidate
            }
        }
        return newest
    }

    private fun bestEnabledProvider(locationManager: LocationManager): String? {
        val preferred = listOf(
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
            LocationManager.PASSIVE_PROVIDER
        )
        for (provider in preferred) {
            try {
                if (locationManager.isProviderEnabled(provider)) return provider
            } catch (ignored: Exception) {
                // Provider unavailable on this device.
            }
        }
        return null
    }

    private fun locationToMap(location: Location): Map<String, Any> {
        val isMock = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            location.isMock
        } else {
            @Suppress("DEPRECATION")
            location.isFromMockProvider
        }
        return mapOf(
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "accuracy" to if (location.hasAccuracy()) location.accuracy.toDouble() else -1.0,
            "provider" to (location.provider ?: "unknown"),
            "isMock" to isMock,
            "time" to location.time
        )
    }

    // ------------------------------------------------------------- gallery

    /**
     * Decodes the composed PNG (off the main thread), compresses it to JPEG
     * and writes it to Pictures/LocationStamp — via MediaStore on Q+ and via
     * a plain file + media scan on older devices. Replies only after the
     * bytes are on disk, so a success path always has a real saved path.
     */
    private fun saveJpegToGallery(call: MethodCall, result: MethodChannel.Result) {
        val png = call.argument<ByteArray>("png")
        val fileName = call.argument<String>("fileName")
        if (png == null || png.isEmpty() || fileName.isNullOrBlank()) {
            result.error("INVALID_ARGUMENT", "png and fileName are required", null)
            return
        }

        backgroundExecutor.execute {
            var reply: Pair<String?, String?>? = null // (successPath, errorCode)
            try {
                val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
                    ?: throw IllegalStateException("Could not decode the photo")
                val simulated = call.argument<Map<String, Any?>>("simulated")
                val eventTime = (simulated?.get("captureTimeMs") as? Number)?.toLong()?.let {
                    java.time.Instant.ofEpochMilli(it).atZone(java.time.ZoneId.systemDefault())
                }
                val width = bitmap.width
                val height = bitmap.height
                val bytes = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, bytes)
                bitmap.recycle()
                val data = if (simulated != null) {
                    check(eventTime != null) { "Simulated capture time required" }
                    val temp = File.createTempFile("simulated-stamp-", ".jpg", cacheDir)
                    try {
                        temp.writeBytes(bytes.toByteArray())
                        com.relocation.app.virtualcamera.CaptureMetadataWriter.write(temp, eventTime,
                            width, height, simulated["originalDate"] as? String, simulated["video"] == true)
                        temp.readBytes()
                    } finally { temp.delete() }
                } else bytes.toByteArray()

                val savedPath = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    saveViaMediaStore(data, fileName, eventTime?.toInstant()?.toEpochMilli())
                } else {
                    saveToPublicPictures(data, fileName, eventTime?.toInstant()?.toEpochMilli())
                }
                reply = savedPath to null
            } catch (e: SecurityException) {
                reply = null to "STORAGE_PERMISSION"
            } catch (e: Exception) {
                reply = null to (e.message ?: "SAVE_FAILED")
            }
            mainHandler.post {
                val pair = reply
                if (pair == null) {
                    result.error("SAVE_FAILED", "Save did not run", null)
                } else if (pair.first != null) {
                    result.success(pair.first)
                } else {
                    result.error(pair.second ?: "SAVE_FAILED", "Could not save the photo", null)
                }
            }
        }
    }

    /** Q+ MediaStore insert with IS_PENDING so only complete files exist. */
    private fun saveViaMediaStore(data: ByteArray, fileName: String, captureTime: Long? = null): String {
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(
                MediaStore.Images.Media.RELATIVE_PATH,
                Environment.DIRECTORY_PICTURES + File.separator + GALLERY_DIR
            )
            put(MediaStore.Images.Media.IS_PENDING, 1)
            if (captureTime != null) {
                put(MediaStore.Images.Media.DATE_TAKEN, captureTime)
                put(MediaStore.Images.Media.DATE_ADDED, captureTime / 1000)
                put(MediaStore.Images.Media.DATE_MODIFIED, captureTime / 1000)
            }
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("MediaStore refused the insert")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                out.write(data)
                out.flush()
            } ?: throw IllegalStateException("Could not open the output stream")
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        values.clear()
        values.put(MediaStore.Images.Media.IS_PENDING, 0)
        if (captureTime != null) values.put(MediaStore.Images.Media.DATE_TAKEN, captureTime)
        resolver.update(uri, values, null, null)
        return uri.toString()
    }

    /** Pre-Q: plain file under Pictures/LocationStamp + media scan. */
    private fun saveToPublicPictures(data: ByteArray, fileName: String, captureTime: Long? = null): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            ContextCompat.checkSelfPermission(
                this, Manifest.permission.WRITE_EXTERNAL_STORAGE
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("WRITE_EXTERNAL_STORAGE is not granted")
        }
        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
            GALLERY_DIR
        )
        if (!dir.exists() && !dir.mkdirs()) {
            throw IllegalStateException("Could not create ${dir.absolutePath}")
        }
        val file = File(dir, fileName)
        FileOutputStream(file).use { it.write(data) }
        if (captureTime != null) file.setLastModified(captureTime)
        MediaScannerConnection.scanFile(this, arrayOf(file.absolutePath), arrayOf("image/jpeg"), null)
        return file.absolutePath
    }

    /** Best-effort reverse geocode for the stamp; null is a normal outcome. */
    private fun reverseGeocode(call: MethodCall, result: MethodChannel.Result) {
        val latitude = call.argument<Number>("latitude")?.toDouble()
        val longitude = call.argument<Number>("longitude")?.toDouble()
        if (latitude == null || longitude == null) {
            result.error("INVALID_ARGUMENT", "latitude and longitude are required", null)
            return
        }

        backgroundExecutor.execute {
            var line: String? = null
            try {
                // Synchronous API (deprecated but works on every API level and
                // runs on this background thread — no main-thread blocking).
                @Suppress("DEPRECATION")
                val addresses = Geocoder(this, Locale.getDefault())
                    .getFromLocation(latitude, longitude, 1)
                if (addresses != null && addresses.isNotEmpty()) {
                    line = addresses[0].getAddressLine(0)
                }
            } catch (ignored: Exception) {
                // No network / no geocoder — the stamp simply omits the address.
            }
            mainHandler.post { result.success(line) }
        }
    }

    // ------------------------------------------------------------------ helpers

    private fun readFix(
        arguments: Any?,
        result: MethodChannel.Result
    ): MockFix? {
        @Suppress("UNCHECKED_CAST")
        val args = arguments as? Map<String, Any?>
        val latitude = (args?.get("latitude") as? Number)?.toDouble()
        val longitude = (args?.get("longitude") as? Number)?.toDouble()

        if (latitude == null || longitude == null) {
            result.error("INVALID_ARGUMENT", "latitude and longitude are required", null)
            return null
        }
        if (latitude.isNaN() || longitude.isNaN() ||
            latitude < -90.0 || latitude > 90.0 ||
            longitude < -180.0 || longitude > 180.0
        ) {
            result.error(
                "INVALID_ARGUMENT",
                "Latitude must be within -90..90 and longitude within -180..180",
                null
            )
            return null
        }

        // Optional fields (spec §9); missing values fall back to standstill.
        val speed = ((args["speed"] as? Number)?.toFloat() ?: 0f).coerceAtLeast(0f)
        val bearingRaw = (args["bearing"] as? Number)?.toFloat() ?: 0f
        val bearing = if (bearingRaw.isNaN()) 0f else ((bearingRaw % 360f) + 360f) % 360f
        val altitude = (args["altitude"] as? Number)?.toDouble() ?: 0.0
        val accuracy = ((args["accuracy"] as? Number)?.toFloat() ?: 3f).coerceAtLeast(0f)

        return MockFix(latitude, longitude, speed, bearing, altitude, accuracy)
    }

    private fun hasLocationPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.ACCESS_COARSE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED
    }

    private fun openDeveloperSettings(result: MethodChannel.Result) {
        val developmentSettings = Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        val canOpen = developmentSettings.resolveActivity(packageManager) != null
        if (canOpen) {
            startActivity(developmentSettings)
            result.success(true)
            return
        }

        // Fall back to this app's details page so the user can still act.
        val details = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", packageName, null)
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        if (details.resolveActivity(packageManager) != null) {
            startActivity(details)
            result.success(true)
        } else {
            result.success(false)
        }
    }
}
