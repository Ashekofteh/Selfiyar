package ir.ac.uk.bahonar_nut

import android.content.SharedPreferences

/**
 * Type-safe helpers for the plain key-value store backed by [SharedPreferences].
 *
 * Keeps the 64-bit integer and nullable-boolean contracts consistent with
 * [PlainStore] on the Dart side and supports backward-compatible reads of
 * legacy 32-bit `Int` entries.
 */
object PlainStorePrefs {

    fun readInt(preferences: SharedPreferences, key: String?): Long? {
        if (key == null || !preferences.contains(key)) return null
        return try {
            preferences.getLong(key, 0L)
        } catch (_: ClassCastException) {
            try {
                preferences.getInt(key, 0).toLong()
            } catch (_: ClassCastException) {
                null
            }
        }
    }

    fun writeInt(preferences: SharedPreferences, key: String, value: Number) {
        preferences.edit().putLong(key, value.toLong()).apply()
    }

    fun readBool(preferences: SharedPreferences, key: String?): Boolean? {
        if (key == null || !preferences.contains(key)) return null
        return try {
            preferences.getBoolean(key, false)
        } catch (_: ClassCastException) {
            null
        }
    }

    fun writeBool(preferences: SharedPreferences, key: String, value: Boolean) {
        preferences.edit().putBoolean(key, value).apply()
    }
}
