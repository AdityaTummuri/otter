package io.github.adityatummuri.otter

import android.content.Context

class Prefs(context: Context) {
    private val prefs = context.getSharedPreferences("otter", Context.MODE_PRIVATE)

    var terminalUrl: String?
        get() = prefs.getString(KEY_TERMINAL_URL, null)
        set(value) = prefs.edit().putString(KEY_TERMINAL_URL, value).apply()

    var ideUrl: String?
        get() = prefs.getString(KEY_IDE_URL, null)
        set(value) = prefs.edit().putString(KEY_IDE_URL, value).apply()

    var showingIde: Boolean
        get() = prefs.getBoolean(KEY_SHOWING_IDE, false)
        set(value) = prefs.edit().putBoolean(KEY_SHOWING_IDE, value).apply()

    var keepScreenOn: Boolean
        get() = prefs.getBoolean(KEY_KEEP_SCREEN_ON, true)
        set(value) = prefs.edit().putBoolean(KEY_KEEP_SCREEN_ON, value).apply()

    var showKeyBar: Boolean
        get() = prefs.getBoolean(KEY_SHOW_KEY_BAR, true)
        set(value) = prefs.edit().putBoolean(KEY_SHOW_KEY_BAR, value).apply()

    /** Terminal font size in px; 0 means "use ttyd's default". */
    var fontSize: Int
        get() = prefs.getInt(KEY_FONT_SIZE, 0)
        set(value) = prefs.edit().putInt(KEY_FONT_SIZE, value).apply()

    /** The URL the main screen should currently show. */
    val activeUrl: String?
        get() = if (showingIde && !ideUrl.isNullOrEmpty()) ideUrl else terminalUrl

    private companion object {
        const val KEY_TERMINAL_URL = "terminal_url"
        const val KEY_IDE_URL = "ide_url"
        const val KEY_SHOWING_IDE = "showing_ide"
        const val KEY_KEEP_SCREEN_ON = "keep_screen_on"
        const val KEY_SHOW_KEY_BAR = "show_key_bar"
        const val KEY_FONT_SIZE = "font_size"
    }
}
