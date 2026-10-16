package com.relocation.app.virtualcamera

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.net.Uri
import java.io.File
import java.util.UUID

/** Atomic selection replacement: a failed import retains the previous source. */
internal class MediaSelectionManager(
    private val context: Context,
    private val directory: File,
    private val prefs: SharedPreferences
) {
    init { check(directory.isDirectory || directory.mkdirs()) }
    fun restore(): Map<String, Any>? {
        val name = prefs.getString("source", null) ?: return null
        val source = File(directory, name)
        check(source.isFile) { "Selected media missing; select it again" }
        return describe(source, prefs.getBoolean("video", false))
    }
    fun remove() {
        check(prefs.edit().clear().commit())
        directory.listFiles()?.forEach { it.delete() }
    }
    fun importSource(uri: Uri, video: Boolean): Map<String, Any> {

            val file = File(directory, UUID.randomUUID().toString())
            var committed = false
            try {
                context.contentResolver.openInputStream(uri)?.use { input ->
                    file.outputStream().use { output ->
                        val buffer = ByteArray(65536); var total = 0L
                        while (true) {
                            val count = input.read(buffer); if (count < 0) break
                            total += count; check(total <= 512L * 1024 * 1024) { "Media exceeds 512 MB import limit" }
                            output.write(buffer, 0, count)
                        }
                    }
                } ?: error("Media could not be opened")
                val details = describe(file, video)
                val old = prefs.getString("source", null)
                check(prefs.edit().putString("source", file.name).putBoolean("video", video).commit())
                committed = true
                if (old != null) { File(directory, old).delete(); File(directory, "$old.preview.jpg").delete() }
                return details
            } finally {
                if (!committed) { file.delete(); File(file.absolutePath + ".preview.jpg").delete() }
            }
        
    }
    private fun describe(file: File, video: Boolean): Map<String, Any> {
        val bitmap = VirtualFrameProvider.frame(file, video, 0)
        return try {
            if (video) File(file.absolutePath + ".preview.jpg").outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 80, it) }
            mapOf("path" to file.absolutePath, "video" to video, "width" to bitmap.width, "height" to bitmap.height) }
        finally { bitmap.recycle() }
    }


}
