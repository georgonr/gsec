/*
 * GSEC (b4, gSecCore rename): where LoRa keeps its data on the phone — the radio preferences and the per-account
 * databases. The first access moves the data of builds before the gSecCore rename to the new names.
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 */
package io.element.android.features.lora.impl

import android.content.Context
import android.content.SharedPreferences
import java.io.File

internal object LoRaStorage {
    const val PREFS = "gseccore_radio"
    private const val DIR = "gseccore"

    // The names before the gSecCore rename (b3 and older)
    private const val OLD_PREFS = "gcore_radio"
    private const val OLD_DIR = "gcore"

    @Volatile private var migrated = false

    fun prefs(context: Context): SharedPreferences {
        migrate(context)
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    }

    fun dir(context: Context): File {
        migrate(context)
        return File(context.noBackupFilesDir, DIR)
    }

    private fun migrate(context: Context) {
        if (migrated) return
        synchronized(this) {
            if (migrated) return
            runCatching {
                val oldDir = File(context.noBackupFilesDir, OLD_DIR)
                val newDir = File(context.noBackupFilesDir, DIR)
                if (oldDir.isDirectory && !newDir.exists()) oldDir.renameTo(newDir)
            }
            runCatching {
                val old = context.getSharedPreferences(OLD_PREFS, Context.MODE_PRIVATE)
                val entries = old.all
                if (entries.isNotEmpty()) {
                    val target = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    if (target.all.isEmpty()) {
                        val editor = target.edit()
                        for ((key, value) in entries) {
                            @Suppress("UNCHECKED_CAST")
                            when (value) {
                                is String -> editor.putString(key, value)
                                is Boolean -> editor.putBoolean(key, value)
                                is Int -> editor.putInt(key, value)
                                is Long -> editor.putLong(key, value)
                                is Float -> editor.putFloat(key, value)
                                is Set<*> -> editor.putStringSet(key, value as Set<String>)
                            }
                        }
                        editor.commit()
                    }
                    old.edit().clear().commit()
                    context.deleteSharedPreferences(OLD_PREFS)
                }
            }
            migrated = true
        }
    }
}
