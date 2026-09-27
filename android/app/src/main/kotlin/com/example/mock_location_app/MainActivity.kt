package com.example.mock_location_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL_NAME = "com.example.location_override/location"
        private const val LOCATION_TIMEOUT_MS = 10_000L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val locationRequestInFlight = AtomicBoolean(false)

    private var pendingLocationResult: MethodChannel.Result? = null
    private var pendingTimeout: Runnable? = null
    private var pendingSingleUpdateListener: LocationListener? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCurrentLocation" -> getCurrentLocation(result)
                    "startMockLocation" -> {
                        val coords = readCoordinates(call.arguments, result) ?: return@setMethodCallHandler
                        startMockLocation(coords.first, coords.second, result)
                    }
                    "updateMockLocation" -> {
                        val coords = readCoordinates(call.arguments, result) ?: return@setMethodCallHandler
                        updateMockLocation(coords.first, coords.second, result)
                    }
                    "stopMockLocation" -> stopMockLocation(result)
                    "getMockLocationStatus" ->
                        result.success(MockLocationManager.getInstance(this).isRunning)
                    "isMockLocationAppSelected" ->
                        result.success(MockLocationManager.isMockLocationAppSelected(this))
                    "openDeveloperSettings" -> openDeveloperSettings(result)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        cancelPendingLocationRequest()
        super.onDestroy()
    }

    // ------------------------------------------------------------- mock control

    private fun startMockLocation(latitude: Double, longitude: Double, result: MethodChannel.Result) {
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
                "This app is not selected as the mock location app. " +
                    "Go to Developer Options -> Select mock location app -> " +
                    "select this application.",
                null
            )
            return
        }

        val manager = MockLocationManager.getInstance(this)
        try {
            manager.start(latitude, longitude)
        } catch (e: SecurityException) {
            result.error(
                "MOCK_APP_NOT_SELECTED",
                e.message
                    ?: "Android rejected the mock location. Select this app as the mock location app.",
                null
            )
            return
        } catch (e: IllegalArgumentException) {
            result.error("INVALID_ARGUMENT", e.message ?: "Invalid coordinates", null)
            return
        }

        try {
            MockLocationService.start(this, latitude, longitude)
        } catch (e: Exception) {
            manager.stop()
            result.error(
                "SERVICE_ERROR",
                e.message ?: "Unable to start the mock location service",
                null
            )
            return
        }

        result.success(true)
    }

    private fun updateMockLocation(latitude: Double, longitude: Double, result: MethodChannel.Result) {
        val manager = MockLocationManager.getInstance(this)
        if (!manager.isRunning) {
            // Service died or was never started: fall back to a full start.
            startMockLocation(latitude, longitude, result)
            return
        }

        try {
            manager.update(latitude, longitude)
            MockLocationService.start(this, latitude, longitude)
        } catch (e: SecurityException) {
            result.error("MOCK_APP_NOT_SELECTED", e.message ?: "Mock location denied", null)
            return
        } catch (e: IllegalArgumentException) {
            result.error("INVALID_ARGUMENT", e.message ?: "Invalid coordinates", null)
            return
        } catch (e: Exception) {
            result.error(
                "SERVICE_ERROR",
                e.message ?: "Unable to update the mock location",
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
            result.error("SERVICE_ERROR", e.message ?: "Unable to stop mock location", null)
        }
    }

    // ------------------------------------------------------------- current fix

    private fun getCurrentLocation(result: MethodChannel.Result) {
        if (!hasLocationPermission()) {
            result.error(
                "PERMISSION_DENIED",
                "Location permission is not granted.",
                null
            )
            return
        }

        val locationManager = getSystemService(LocationManager::class.java)
        lastKnownLocation(locationManager)?.let {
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
        if (!locationRequestInFlight.compareAndSet(true, false)) return

        clearTimeoutAndListener()
        val result = pendingLocationResult ?: return
        pendingLocationResult = null

        val resolved = location ?: lastKnownLocation(getSystemService(LocationManager::class.java))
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

    private fun lastKnownLocation(locationManager: LocationManager): Location? {
        var newest: Location? = null
        for (provider in locationManager.allProviders) {
            val candidate = try {
                locationManager.getLastKnownLocation(provider)
            } catch (e: SecurityException) {
                null
            } ?: continue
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

    // ------------------------------------------------------------------ helpers

    private fun readCoordinates(
        arguments: Any?,
        result: MethodChannel.Result
    ): Pair<Double, Double>? {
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
        return latitude to longitude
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
