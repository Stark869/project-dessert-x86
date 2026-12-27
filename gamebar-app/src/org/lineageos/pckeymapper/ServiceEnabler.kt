package org.lineageos.pckeymapper

import android.content.ComponentName
import android.content.Context
import android.provider.Settings
import org.dessert86.gamebar.helper.PrivilegedPort

/** Whether this app's accessibility service is on, and the switch for it (the helper writes the setting). */
object ServiceEnabler {
    fun isEnabled(context: Context): Boolean {
        val own = ComponentName(context, KeyMapperService::class.java)
        return Settings.Secure.getString(context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
            .orEmpty().split(":").any { ComponentName.unflattenFromString(it) == own }
    }

    fun enable(context: Context, port: PrivilegedPort) {
        if (!isEnabled(context)) port.setServiceOn(true)
    }

    fun disable(port: PrivilegedPort) = port.setServiceOn(false)
}
