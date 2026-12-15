package io.github.adityatummuri.otter

import android.webkit.JavascriptInterface

/**
 * Exposed to page JavaScript as `OtterAndroid`. Deliberately tiny: the only thing a page
 * can do through it is update the highlight of the app's Ctrl/Alt buttons.
 */
class TerminalBridge(private val listener: (ctrl: Boolean, alt: Boolean) -> Unit) {
    @JavascriptInterface
    fun onModifiers(ctrl: Boolean, alt: Boolean) {
        listener(ctrl, alt)
    }
}
