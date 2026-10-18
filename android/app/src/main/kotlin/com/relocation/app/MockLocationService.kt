package com.relocation.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.util.Log
import java.util.Locale

/**
 * Foreground service that keeps the mock location alive while the app is in
 * the background.
 *
 * Started with [start] when the user presses "Change Location" (or when the
 * coordinates are updated) and torn down with [stop]. The periodic publishing
 * itself is performed by [MockLocationManager].
 *
 * The service is intentionally not sticky: simulation must never restart by
 * itself after the process dies or the device reboots.
 */
class MockLocationService : Service() {

    companion object {
        private const val TAG = "MockLocationService"
        private const val CHANNEL_ID = "mock_location_channel"
        private const val NOTIFICATION_ID = 1001

        const val EXTRA_LATITUDE = "latitude"
        const val EXTRA_LONGITUDE = "longitude"

        /** Starts (or re-targets) the foreground service. */
        fun start(context: Context, latitude: Double, longitude: Double) {
            val intent = Intent(context, MockLocationService::class.java)
                .putExtra(EXTRA_LATITUDE, latitude)
                .putExtra(EXTRA_LONGITUDE, longitude)
            context.startForegroundService(intent)
        }

        /** Stops the service; [MockLocationService.onDestroy] cleans up. */
        fun stop(context: Context) {
            context.stopService(Intent(context, MockLocationService::class.java))
        }
    }

    private lateinit var mockLocationManager: MockLocationManager

    override fun onCreate() {
        super.onCreate()
        DeveloperModeResetPolicy.get(this)
        mockLocationManager = MockLocationManager.getInstance(this)
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (DeveloperModeResetPolicy.get(this).pending()) {
            shutdown()
            return START_NOT_STICKY
        }
        val latitude = intent?.getDoubleExtra(EXTRA_LATITUDE, mockLocationManager.latitude)
            ?: mockLocationManager.latitude
        val longitude = intent?.getDoubleExtra(EXTRA_LONGITUDE, mockLocationManager.longitude)
            ?: mockLocationManager.longitude

        // Must be called first: the system expects startForeground() shortly
        // after a startForegroundService() call.
        try {
            startAsForeground(latitude, longitude)
        } catch (e: Exception) {
            Log.e(TAG, "Unable to promote service to foreground", e)
            shutdown()
            return START_NOT_STICKY
        }

        try {
            mockLocationManager.start(latitude, longitude)
            updateNotification(latitude, longitude)
        } catch (e: SecurityException) {
            Log.e(TAG, "Mock location not permitted", e)
            shutdown()
        } catch (e: IllegalArgumentException) {
            Log.e(TAG, "Invalid relocation request", e)
            shutdown()
        }

        return START_NOT_STICKY
    }

    override fun onDestroy() {
        mockLocationManager.stop()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // ----------------------------------------------------------------- private

    private fun shutdown() {
        mockLocationManager.stop()
        stopSelf()
    }

    private fun startAsForeground(latitude: Double, longitude: Double) {
        val notification = buildNotification(latitude, longitude)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotification(latitude: Double, longitude: Double) {
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, buildNotification(latitude, longitude))
    }

    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Relocation",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Shown while a location override is running"
            setShowBadge(false)
        }
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(latitude: Double, longitude: Double): Notification {
        val text = String.format(
            Locale.US,
            "Simulating %.5f, %.5f",
            latitude,
            longitude
        )
        // Tapping the ongoing notification opens the app.
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?.apply { addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP) }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent ?: Intent(),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Relocation active")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
    }
}
