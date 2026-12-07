package ir.ac.uk.bahonar_nut

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlainStorePrefsTest {

    private class FakeSharedPreferences : SharedPreferences {
        private val data = linkedMapOf<String, Any?>()

        override fun getAll(): MutableMap<String, *> = LinkedHashMap(data)

        override fun getString(key: String?, defValue: String?): String? {
            if (key == null || !data.containsKey(key)) return defValue
            return data[key] as? String ?: throw ClassCastException("Not a String")
        }

        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? {
            if (key == null || !data.containsKey(key)) return defValues
            @Suppress("UNCHECKED_CAST")
            return (data[key] as? Set<String>)?.toMutableSet()
                ?: throw ClassCastException("Not a Set<String>")
        }

        override fun getInt(key: String?, defValue: Int): Int {
            if (key == null || !data.containsKey(key)) return defValue
            return data[key] as? Int ?: throw ClassCastException("Not an Int")
        }

        override fun getLong(key: String?, defValue: Long): Long {
            if (key == null || !data.containsKey(key)) return defValue
            return data[key] as? Long ?: throw ClassCastException("Not a Long")
        }

        override fun getFloat(key: String?, defValue: Float): Float {
            if (key == null || !data.containsKey(key)) return defValue
            return data[key] as? Float ?: throw ClassCastException("Not a Float")
        }

        override fun getBoolean(key: String?, defValue: Boolean): Boolean {
            if (key == null || !data.containsKey(key)) return defValue
            return data[key] as? Boolean ?: throw ClassCastException("Not a Boolean")
        }

        override fun contains(key: String?): Boolean = key != null && data.containsKey(key)

        override fun edit(): SharedPreferences.Editor = Editor()

        override fun registerOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) {}

        override fun unregisterOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) {}

        private inner class Editor : SharedPreferences.Editor {
            private val pending = linkedMapOf<String, Any?>()
            private var clearAll = false

            override fun putString(key: String?, value: String?): SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }

            override fun putStringSet(
                key: String?,
                values: MutableSet<String>?,
            ): SharedPreferences.Editor = apply {
                if (key != null) pending[key] = values?.toSet()
            }

            override fun putInt(key: String?, value: Int): SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }

            override fun putLong(key: String?, value: Long): SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }

            override fun putFloat(key: String?, value: Float): SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }

            override fun putBoolean(key: String?, value: Boolean): SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }

            override fun remove(key: String?): SharedPreferences.Editor = apply {
                if (key != null) pending[key] = REMOVE_SENTINEL
            }

            override fun clear(): SharedPreferences.Editor = apply {
                clearAll = true
                pending.clear()
            }

            override fun commit(): Boolean {
                if (clearAll) data.clear()
                for ((k, v) in pending) {
                    if (v === REMOVE_SENTINEL || v == null) {
                        data.remove(k)
                    } else {
                        data[k] = v
                    }
                }
                return true
            }

            override fun apply() {
                commit()
            }
        }

        private companion object {
            val REMOVE_SENTINEL = Any()
        }
    }

    @Test
    fun `missing key returns null for readInt and readBool`() {
        val prefs = FakeSharedPreferences()

        assertNull(PlainStorePrefs.readInt(prefs, "missing_int"))
        assertNull(PlainStorePrefs.readBool(prefs, "missing_bool"))
    }

    @Test
    fun `null key returns null for readInt and readBool`() {
        val prefs = FakeSharedPreferences()

        assertNull(PlainStorePrefs.readInt(prefs, null))
        assertNull(PlainStorePrefs.readBool(prefs, null))
    }

    @Test
    fun `64-bit long timestamps round-trip via writeInt and readInt`() {
        val prefs = FakeSharedPreferences()
        val timestamps = listOf(1_796_660_000_000L, Long.MAX_VALUE, Long.MIN_VALUE)

        for ((index, ts) in timestamps.withIndex()) {
            val key = "ts_$index"
            PlainStorePrefs.writeInt(prefs, key, ts)
            assertEquals(ts, PlainStorePrefs.readInt(prefs, key))
        }
    }

    @Test
    fun `32-bit int values including minus one round-trip accurately`() {
        val prefs = FakeSharedPreferences()
        val values = listOf(-1, 0, 42)

        for ((index, v) in values.withIndex()) {
            val key = "int_$index"
            PlainStorePrefs.writeInt(prefs, key, v)
            assertEquals(v.toLong(), PlainStorePrefs.readInt(prefs, key))
        }
    }

    @Test
    fun `legacy putInt entries including minus one read back cleanly`() {
        val prefs = FakeSharedPreferences()
        prefs.edit().putInt("legacy_neg", -1).putInt("legacy_pos", 12345).apply()

        assertEquals(-1L, PlainStorePrefs.readInt(prefs, "legacy_neg"))
        assertEquals(12345L, PlainStorePrefs.readInt(prefs, "legacy_pos"))
    }

    @Test
    fun `wrong stored type returns null safely for readInt and readBool`() {
        val prefs = FakeSharedPreferences()
        prefs.edit().putString("str_key", "not_a_number_or_bool").apply()

        assertNull(PlainStorePrefs.readInt(prefs, "str_key"))
        assertNull(PlainStorePrefs.readBool(prefs, "str_key"))
    }

    @Test
    fun `writeBool and readBool distinguish true, false, and absent`() {
        val prefs = FakeSharedPreferences()

        assertNull(PlainStorePrefs.readBool(prefs, "flag"))

        PlainStorePrefs.writeBool(prefs, "flag", false)
        assertEquals(false, PlainStorePrefs.readBool(prefs, "flag"))
        assertFalse(PlainStorePrefs.readBool(prefs, "flag")!!)

        PlainStorePrefs.writeBool(prefs, "flag", true)
        assertEquals(true, PlainStorePrefs.readBool(prefs, "flag"))
        assertTrue(PlainStorePrefs.readBool(prefs, "flag")!!)
    }
}
