package app.koma.reader.mihon

import android.annotation.SuppressLint
import android.content.Context
import android.util.Log
import android.view.ContextThemeWrapper
import androidx.preference.CheckBoxPreference
import androidx.preference.EditTextPreference
import androidx.preference.ListPreference
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.PreferenceGroup
import androidx.preference.PreferenceManager
import androidx.preference.PreferenceScreen
import androidx.preference.SwitchPreferenceCompat
import androidx.preference.TwoStatePreference
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.Source

/**
 * Serializes and updates `androidx.preference.PreferenceScreen` definitions
 * declared by Mihon extensions implementing [ConfigurableSource].
 *
 * Extensions store their settings in `SharedPreferences("source_$sourceId")`,
 * which is the exact file name [PreferenceManager.setSharedPreferencesName]
 * attaches to the synthetic [PreferenceScreen].
 */
object MihonSourcePreferences {
    private const val tag = "MihonSourcePrefs"

    private fun prefsName(sourceId: Long): String = "source_$sourceId"

    @SuppressLint("RestrictedApi")
    private fun buildScreen(context: Context, source: ConfigurableSource, sourceId: Long): PreferenceScreen {
        val themed = ContextThemeWrapper(context, android.R.style.Theme_DeviceDefault)
        val manager = PreferenceManager(themed)
        manager.sharedPreferencesName = prefsName(sourceId)
        val screen = manager.createPreferenceScreen(themed)
        source.setupPreferenceScreen(screen)
        return screen
    }

    /**
     * Collects all configurable preferences from [source] as Flutter-friendly maps.
     * Must be called on the main thread (Preference constructors may touch Looper/Theme).
     */
    fun getPreferences(context: Context, source: Source, sourceId: Long): List<Map<String, Any?>> {
        if (source !is ConfigurableSource) return emptyList()
        return try {
            val screen = buildScreen(context, source, sourceId)
            val prefs = context.getSharedPreferences(prefsName(sourceId), Context.MODE_PRIVATE)
            val out = mutableListOf<Map<String, Any?>>()
            collectGroup(screen, prefs, out)
            out
        } catch (e: Throwable) {
            Log.w(tag, "Failed to read preferences for source $sourceId: ${e.message}")
            emptyList()
        }
    }

    private fun collectGroup(
        group: PreferenceGroup,
        prefs: android.content.SharedPreferences,
        out: MutableList<Map<String, Any?>>,
    ) {
        for (i in 0 until group.preferenceCount) {
            val pref = group.getPreference(i)
            if (!pref.isVisible) continue
            if (pref is PreferenceGroup) {
                collectGroup(pref, prefs, out)
                continue
            }
            val serialized = serializePreference(pref, prefs)
            if (serialized != null) {
                out.add(serialized)
            }
        }
    }

    private fun serializePreference(
        pref: Preference,
        prefs: android.content.SharedPreferences,
    ): Map<String, Any?>? {
        val key = pref.key?.takeIf { it.isNotBlank() } ?: return null
        val title = pref.title?.toString().orEmpty().ifBlank { key }
        val summary = pref.summary?.toString()
        val enabled = pref.isEnabled

        return when (pref) {
            is SwitchPreferenceCompat, is CheckBoxPreference, is TwoStatePreference -> {
                val checked = if (prefs.contains(key)) {
                    prefs.getBoolean(key, (pref as TwoStatePreference).isChecked)
                } else {
                    (pref as TwoStatePreference).isChecked
                }
                mapOf(
                    "type" to "switch",
                    "key" to key,
                    "title" to title,
                    "summary" to summary,
                    "value" to checked,
                    "enabled" to enabled,
                )
            }
            is ListPreference -> {
                val entries = pref.entries?.map { it.toString() } ?: emptyList()
                val entryValues = pref.entryValues?.map { it.toString() } ?: emptyList()
                val current = if (prefs.contains(key)) {
                    prefs.getString(key, pref.value)
                } else {
                    pref.value
                }
                mapOf(
                    "type" to "list",
                    "key" to key,
                    "title" to title,
                    "summary" to summary,
                    "entries" to entries,
                    "entryValues" to entryValues,
                    "value" to current,
                    "enabled" to enabled,
                )
            }
            is MultiSelectListPreference -> {
                val entries = pref.entries?.map { it.toString() } ?: emptyList()
                val entryValues = pref.entryValues?.map { it.toString() } ?: emptyList()
                val current = if (prefs.contains(key)) {
                    prefs.getStringSet(key, pref.values)?.toList() ?: emptyList()
                } else {
                    pref.values?.toList() ?: emptyList()
                }
                mapOf(
                    "type" to "multiselect",
                    "key" to key,
                    "title" to title,
                    "summary" to summary,
                    "entries" to entries,
                    "entryValues" to entryValues,
                    "values" to current,
                    "enabled" to enabled,
                )
            }
            is EditTextPreference -> {
                val current = if (prefs.contains(key)) {
                    prefs.getString(key, pref.text) ?: ""
                } else {
                    pref.text ?: ""
                }
                mapOf(
                    "type" to "text",
                    "key" to key,
                    "title" to title,
                    "summary" to summary,
                    "value" to current,
                    "dialogTitle" to pref.dialogTitle?.toString(),
                    "dialogMessage" to pref.dialogMessage?.toString(),
                    "enabled" to enabled,
                )
            }
            else -> null
        }
    }

    /**
     * Persists [value] into `SharedPreferences("source_$sourceId")` and notifies
     * any `onPreferenceChangeListener` registered by the extension.
     */
    fun setPreference(
        context: Context,
        source: Source?,
        sourceId: Long,
        key: String,
        value: Any?,
    ): Boolean {
        return try {
            val prefs = context.getSharedPreferences(prefsName(sourceId), Context.MODE_PRIVATE)
            val normalizedValue: Any? = when (value) {
                is List<*> -> value.mapNotNull { it?.toString() }.toSet()
                else -> value
            }

            if (source is ConfigurableSource) {
                try {
                    val screen = buildScreen(context, source, sourceId)
                    val target = screen.findPreference<Preference>(key)
                    val listener = target?.onPreferenceChangeListener
                    if (listener != null && normalizedValue != null) {
                        val allowed = listener.onPreferenceChange(target, normalizedValue)
                        if (!allowed) return false
                    }
                } catch (e: Throwable) {
                    Log.w(tag, "onPreferenceChangeListener threw for $sourceId/$key: ${e.message}")
                }
            }

            val editor = prefs.edit()
            when (normalizedValue) {
                null -> editor.remove(key)
                is Boolean -> editor.putBoolean(key, normalizedValue)
                is Int -> editor.putInt(key, normalizedValue)
                is Long -> editor.putLong(key, normalizedValue)
                is Float -> editor.putFloat(key, normalizedValue)
                is String -> editor.putString(key, normalizedValue)
                is Set<*> -> editor.putStringSet(key, normalizedValue.mapNotNull { it?.toString() }.toSet())
                else -> editor.putString(key, normalizedValue.toString())
            }
            editor.apply()
            true
        } catch (e: Throwable) {
            Log.w(tag, "Failed to save preference $sourceId/$key: ${e.message}")
            false
        }
    }
}
