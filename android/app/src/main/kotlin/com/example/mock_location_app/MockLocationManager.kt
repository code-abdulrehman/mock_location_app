package com.example.mock_location_app

import android.Manifest
import android.app.AppOpsManager
import android.content.Context
import android.content.pm.PackageManager
import android.location.Criteria
import android.location.Location
import android.location.LocationManager
import android.location.provider.ProviderProperties
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat

/**
 * Owns the Android test provider used to inject mock coordinates.
 *
 * The test provider is registered with [LocationManager.addTestProvider] and
 * refreshed every [UPDATE_INTERVAL_MS] milliseconds with a fully populated
 * [Location] (latitude, longitude, accuracy, timestamp, elapsed realtime nanos
 * and provider name).
 *
 * All state lives in a process wide singleton so that the activity and the
 * foreground service share the same registration.
 */
class MockLocationManager private constructor(context: Context) {

    companion object {
        private const val TAG = "MockLocationManager"

        /** The provider overridden by this app, so every app sees the mock fix. */
        const val PROVIDER = LocationManager.GPS_PROVIDER

        const val UPDATE_INTERVAL_MS = 1000L
        private const val ACCURACY_METERS = 3.0f

        @Volatile
        private var instance: MockLocationManager? = null

        fun getInstance(context: Context): MockLocationManager {
            return instance ?: synchronized(this) {
                instance ?: MockLocationManager(context.applicationContext).also {
                    instance = it
                }
            }
        }

        /**
         * True when the user picked this application in
         * Developer Options -> Select mock location app.
         */
        fun isMockLocationAppSelected(context: Context): Boolean {
            val appOps = context.getSystemService(AppOpsManager::class.java) ?: return false
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                appOps.unsafeCheckOpNoThrow(
                    AppOpsManager.OPSTR_MOCK_LOCATION,
                    Process.myUid(),
                    context.packageName
                )
            } else {
                @Suppress("DEPRECATION")
                appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_MOCK_LOCATION,
                    Process.myUid(),
                    context.packageName
                )
            }
            return mode == AppOpsManager.MODE_ALLOWED
        }
    }

    private val context: Context = context.applicationContext
    private val locationManager: LocationManager =
        context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private val handler = Handler(Looper.getMainLooper())

    private var targetLatitude = 0.0
    private var targetLongitude = 0.0
    private var registered = false
    private var publishing = false
    private var running = false

    private val publishRunnable = object : Runnable {
        override fun run() {
            if (!publishing) return
            publish()
            handler.postDelayed(this, UPDATE_INTERVAL_MS)
        }
    }

    val isRunning: Boolean
        get() = running

    val latitude: Double
        get() = targetLatitude

    val longitude: Double
        get() = targetLongitude

    /**
     * Registers the test provider and starts publishing the given coordinates.
     *
     * Safe to call repeatedly: registration only happens once, later calls
     * simply replace the coordinates.
     *
     * @throws SecurityException when the app lacks location permission or is
     * not selected as the mock location app.
     * @throws IllegalArgumentException when the provider cannot be created.
     */
    @Synchronized
    @Throws(SecurityException::class, IllegalArgumentException::class)
    fun start(latitude: Double, longitude: Double) {
        validateCoordinates(latitude, longitude)
        ensureAllowed()

        targetLatitude = latitude
        targetLongitude = longitude

        if (!registered) {
            registerProvider()
        }
        locationManager.setTestProviderEnabled(PROVIDER, true)

        if (!publishing) {
            publishing = true
            handler.removeCallbacks(publishRunnable)
            handler.postDelayed(publishRunnable, UPDATE_INTERVAL_MS)
        }

        publish()
        running = true
        Log.i(TAG, "Mock location started at $latitude, $longitude")
    }

    /** Replaces the coordinates being published without restarting the loop. */
    @Synchronized
    @Throws(SecurityException::class, IllegalArgumentException::class)
    fun update(latitude: Double, longitude: Double) {
        validateCoordinates(latitude, longitude)
        if (!running) {
            start(latitude, longitude)
            return
        }
        targetLatitude = latitude
        targetLongitude = longitude
        publish()
        Log.i(TAG, "Mock location updated to $latitude, $longitude")
    }

    /** Stops publishing and restores the normal provider behaviour. */
    @Synchronized
    fun stop() {
        publishing = false
        handler.removeCallbacks(publishRunnable)
        running = false

        if (registered) {
            try {
                locationManager.removeTestProvider(PROVIDER)
            } catch (e: IllegalArgumentException) {
                Log.w(TAG, "removeTestProvider ignored: ${e.message}")
            } catch (e: SecurityException) {
                Log.w(TAG, "removeTestProvider denied: ${e.message}")
            }
            registered = false
        }
        Log.i(TAG, "Mock location stopped")
    }

    // ----------------------------------------------------------------- private

    private fun validateCoordinates(latitude: Double, longitude: Double) {
        if (latitude.isNaN() || longitude.isNaN() ||
            latitude < -90.0 || latitude > 90.0 ||
            longitude < -180.0 || longitude > 180.0
        ) {
            throw IllegalArgumentException(
                "Latitude must be within -90..90 and longitude within -180..180"
            )
        }
    }

    private fun ensureAllowed() {
        val granted = ContextCompat.checkSelfPermission(
            context, Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(
                context, Manifest.permission.ACCESS_COARSE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED

        if (!granted) {
            throw SecurityException("Location permission is not granted")
        }
        if (!isMockLocationAppSelected(context)) {
            throw SecurityException(
                "App is not selected as the mock location app. " +
                    "Developer Options -> Select mock location app"
            )
        }
    }

    private fun registerProvider() {
        // A previous run (or a crash) may have left the provider behind.
        try {
            locationManager.removeTestProvider(PROVIDER)
        } catch (ignored: IllegalArgumentException) {
            // Provider was not registered, nothing to remove.
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            locationManager.addTestProvider(PROVIDER, providerProperties())
        } else {
            // Criteria.POWER_LOW / ACCURACY_FINE are the same values the
            // pre-API 31 LocationProvider constants used.
            @Suppress("DEPRECATION")
            locationManager.addTestProvider(
                PROVIDER,
                false,  // requiresNetwork
                false,  // requiresSatellite
                false,  // requiresCell
                false,  // hasMonetaryCost
                true,   // supportsAltitude
                true,   // supportsSpeed
                true,   // supportsBearing
                Criteria.POWER_LOW,
                Criteria.ACCURACY_FINE
            )
        }
        registered = true
    }

    private fun providerProperties(): ProviderProperties {
        return ProviderProperties.Builder()
            .setHasMonetaryCost(false)
            .setHasAltitudeSupport(true)
            .setHasSpeedSupport(true)
            .setHasBearingSupport(true)
            .setPowerUsage(ProviderProperties.POWER_USAGE_LOW)
            .setAccuracy(ProviderProperties.ACCURACY_FINE)
            .build()
    }

    private fun publish() {
        if (!registered) return
        val location = buildLocation()
        try {
            locationManager.setTestProviderLocation(PROVIDER, location)
        } catch (e: SecurityException) {
            Log.e(TAG, "setTestProviderLocation denied, stopping", e)
            stop()
        } catch (e: IllegalArgumentException) {
            Log.w(TAG, "setTestProviderLocation failed, re-registering", e)
            try {
                registerProvider()
                locationManager.setTestProviderLocation(PROVIDER, location)
            } catch (retry: Exception) {
                Log.e(TAG, "Unable to publish mock location", retry)
                stop()
            }
        }
    }

    private fun buildLocation(): Location {
        return Location(PROVIDER).apply {
            latitude = targetLatitude
            longitude = targetLongitude
            accuracy = ACCURACY_METERS
            time = System.currentTimeMillis()
            elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
            bearing = 0f
            speed = 0f
            verticalAccuracyMeters = ACCURACY_METERS
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                bearingAccuracyDegrees = 1f
                speedAccuracyMetersPerSecond = 0.1f
            }
        }
    }
}
