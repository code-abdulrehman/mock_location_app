package com.relocation.app.virtualcamera.hook

/** Replaced only when a compatible framework actually loads Relocation in its own process. */
object ModuleProbe {
    @JvmStatic fun active(): Boolean = false
}
