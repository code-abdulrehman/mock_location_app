package com.relocation.app

import android.content.Context
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings

/** Opt-in observer. No polling, privileged writes, or change when consent is OFF. */
class DeveloperModeResetPolicy private constructor(private val context: Context) {
    private val prefs = context.getSharedPreferences("location_safety", 0)
    private var previous = prefs.getBoolean("lastDeveloperState", developerEnabled())
    private val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) { check() }
    }
    var monitorAvailable = false
        private set
    init {
        try {
        context.contentResolver.registerContentObserver(
            Settings.Global.getUriFor(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED), false, observer)
        monitorAvailable = true
        check()
        } catch (_: RuntimeException) { /* Unsupported guest/OEM settings provider; do not crash startup. */ }
    }
    private fun developerEnabled() = Settings.Global.getInt(context.contentResolver,
        Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1
    fun enabled() = prefs.getBoolean("resetOnDeveloperOff", false)
    fun setEnabled(value: Boolean) {
        check(!value || monitorAvailable) { "Developer Options monitoring unavailable" }
        check(prefs.edit().putBoolean("resetOnDeveloperOff", value)
            .apply { if (!value) remove("pending") }.commit())
        previous = developerEnabled() // enabling consent is not an OFF transition
        prefs.edit().putBoolean("lastDeveloperState", previous).apply()
    }
    fun pending() = enabled() && prefs.getBoolean("pending", false)
    fun acknowledge() { prefs.edit().remove("pending").apply() }
    private fun check() {
        val current = developerEnabled()
        if (shouldReset(previous, current, enabled())) {
            // The service may be active while the UI is in the background.
            prefs.edit().putBoolean("pending", true).commit()
            MockLocationManager.getInstance(context).stop()
            MockLocationService.stop(context)
        }
        previous = current
        prefs.edit().putBoolean("lastDeveloperState", current).apply()
    }
    companion object {
        @Volatile private var instance: DeveloperModeResetPolicy? = null
        fun get(context: Context) = instance ?: synchronized(this) {
            instance ?: DeveloperModeResetPolicy(context.applicationContext).also { instance = it }
        }
        fun shouldReset(wasEnabled: Boolean, nowEnabled: Boolean, consent: Boolean) =
            consent && wasEnabled && !nowEnabled
    }
}
