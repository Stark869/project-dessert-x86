package org.lineageos.pcterminal

import android.content.Context

/**
 * Project Dessert x86: upstream's DiskHandoff (USB drive from vold to a container and back) needs the hidden StorageManager
 * volume API and MOUNT_UNMOUNT_FILESYSTEMS, which only a platform-signed privileged app gets; Google's platform
 * key is not ours. Same API, no hand-off: a drive stays with Android (release says so), so the two never share
 * it. A later version can ask dessert-linuxd (root) to unmount through vold instead.
 */
class DiskHandoff private constructor() {
    fun findHeldDisks(): Set<String> = emptySet()

    /** false: the drive is still Android's, the daemon does not take it. */
    fun release(@Suppress("UNUSED_PARAMETER") disk: String): Boolean = false

    fun confirm(@Suppress("UNUSED_PARAMETER") disk: String) {}

    fun giveBack(@Suppress("UNUSED_PARAMETER") disk: String) {}

    fun reconcile(@Suppress("UNUSED_PARAMETER") disks: Map<String, String?>) {}

    companion object {
        private val instance = DiskHandoff()

        fun of(@Suppress("UNUSED_PARAMETER") context: Context): DiskHandoff = instance
    }
}
