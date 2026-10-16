package com.relocation.app.virtualcamera

import android.content.Context
import android.content.Intent

/** User-visible launchable apps only; never requests QUERY_ALL_PACKAGES. */
class TargetAppCatalog(private val context: Context) {
    fun list(): List<Map<String, String>> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(intent, 0)
            .filter { it.activityInfo.packageName != context.packageName }
            .distinctBy { it.activityInfo.packageName }
            .map {
                mapOf(
                    "package" to it.activityInfo.packageName,
                    "label" to it.loadLabel(pm).toString()
                )
            }
            .sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it["label"].orEmpty() })
    }
}
