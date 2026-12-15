package io.github.adityatummuri.otter

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.net.http.SslError
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.HttpAuthHandler
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebViewDatabase
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.TextView
import android.widget.Toast

class MainActivity : Activity() {
    private lateinit var prefs: Prefs
    private lateinit var credentials: CredentialStore
    private lateinit var bridgeScript: String

    private lateinit var webView: WebView
    private lateinit var keyBarScroll: HorizontalScrollView
    private lateinit var errorView: LinearLayout
    private lateinit var errorText: TextView
    private val modifierViews = mutableMapOf<String, TextView>()

    private var ctrl = false
    private var alt = false
    private var loadedUrl: String? = null
    private val authAttempts = mutableMapOf<String, Int>()
    private val repeatHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = Prefs(this)
        credentials = CredentialStore(this)

        if (prefs.terminalUrl.isNullOrEmpty()) {
            startActivity(Intent(this, SettingsActivity::class.java))
            finish()
            return
        }

        bridgeScript = assets.open("otter-bridge.js").bufferedReader().use { it.readText() }
        buildUi()
        applyWindowPrefs()

        if (savedInstanceState != null && webView.restoreState(savedInstanceState) != null) {
            loadedUrl = prefs.activeUrl
        } else {
            loadActiveUrl()
        }
    }

    override fun onResume() {
        super.onResume()
        if (!::webView.isInitialized) return
        webView.onResume()
        applyWindowPrefs()
        // Settings may have changed the URL (or IDE/terminal choice) while we were paused.
        if (prefs.activeUrl != loadedUrl) loadActiveUrl()
    }

    override fun onPause() {
        if (::webView.isInitialized) {
            CookieManager.getInstance().flush()
            webView.onPause()
        }
        repeatHandler.removeCallbacksAndMessages(null)
        super.onPause()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (::webView.isInitialized) webView.saveState(outState)
    }

    override fun onDestroy() {
        if (::webView.isInitialized) {
            (webView.parent as? ViewGroup)?.removeView(webView)
            webView.destroy()
        }
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            @Suppress("DEPRECATION")
            super.onBackPressed()
        }
    }

    // ---------------------------------------------------------------- UI

    private fun buildUi() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(getColor(R.color.otter_background))
        }

        val content = FrameLayout(this)
        webView = WebView(this)
        configureWebView(webView)
        content.addView(webView, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        errorView = buildErrorView()
        content.addView(errorView, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        root.addView(content, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))

        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(getColor(R.color.otter_bar))
        }
        val keys = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        Keys.DEFAULT.forEach { keys.addView(keyButton(it)) }
        keyBarScroll = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            addView(keys)
        }
        bar.addView(keyBarScroll, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))

        val menuButton = styledKey("⋮", getString(R.string.menu))
        menuButton.setOnClickListener { showMenu(it) }
        bar.addView(menuButton)
        root.addView(bar, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        setContentView(root)
        fitSystemBars(root)
    }

    private fun buildErrorView(): LinearLayout {
        val pad = dp(24)
        errorText = TextView(this).apply {
            setTextColor(getColor(R.color.otter_key_text))
            gravity = Gravity.CENTER
        }
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(pad, pad, pad, pad)
            setBackgroundColor(getColor(R.color.otter_background))
            visibility = View.GONE
            isClickable = true
            addView(errorText)
            addView(Button(context).apply {
                setText(R.string.retry)
                setOnClickListener { loadActiveUrl() }
            }, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { topMargin = dp(16) })
            addView(Button(context).apply {
                setText(R.string.menu_settings)
                setOnClickListener { openSettings() }
            })
        }
    }

    private fun styledKey(label: String, description: String) = TextView(this).apply {
        text = label
        contentDescription = description
        gravity = Gravity.CENTER
        typeface = Typeface.MONOSPACE
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
        setTextColor(getColor(R.color.otter_key_text))
        minWidth = dp(44)
        minHeight = dp(42)
        setPadding(dp(10), 0, dp(10), 0)
        background = keyBackground(false)
        // Never take focus from the WebView, or the soft keyboard would close on every tap.
        isFocusable = false
        isFocusableInTouchMode = false
        layoutParams = LinearLayout.LayoutParams(WRAP_CONTENT, dp(42)).apply {
            setMargins(dp(2), dp(3), dp(2), dp(3))
        }
    }

    private fun keyBackground(active: Boolean) = GradientDrawable().apply {
        cornerRadius = dp(6).toFloat()
        setColor(getColor(if (active) R.color.otter_accent else R.color.otter_key))
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun keyButton(key: Keys.Key): TextView {
        val view = styledKey(key.label, key.description)
        if (key.kind == Keys.Kind.MODIFIER) modifierViews[key.value] = view

        if (key.repeats) {
            val repeater = object : Runnable {
                override fun run() {
                    onKey(key)
                    repeatHandler.postDelayed(this, REPEAT_INTERVAL_MS)
                }
            }
            view.setOnTouchListener { v, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        v.isPressed = true
                        onKey(key)
                        repeatHandler.postDelayed(repeater, REPEAT_DELAY_MS)
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        v.isPressed = false
                        repeatHandler.removeCallbacks(repeater)
                        if (event.actionMasked == MotionEvent.ACTION_UP) v.performClick()
                    }
                }
                true
            }
        } else {
            view.setOnClickListener { onKey(key) }
        }
        return view
    }

    private fun updateModifierViews() {
        modifierViews["ctrl"]?.background = keyBackground(ctrl)
        modifierViews["alt"]?.background = keyBackground(alt)
        modifierViews["ctrl"]?.setTextColor(getColor(if (ctrl) R.color.otter_accent_text else R.color.otter_key_text))
        modifierViews["alt"]?.setTextColor(getColor(if (alt) R.color.otter_accent_text else R.color.otter_key_text))
    }

    private fun showMenu(anchor: View) {
        val popup = PopupMenu(this, anchor)
        val menu = popup.menu
        menu.add(0, MENU_RELOAD, 0, R.string.menu_reload)
        menu.add(0, MENU_LARGER, 1, R.string.menu_text_larger)
        menu.add(0, MENU_SMALLER, 2, R.string.menu_text_smaller)
        if (!prefs.ideUrl.isNullOrEmpty()) {
            menu.add(0, MENU_SWITCH, 3, if (prefs.showingIde) R.string.menu_open_terminal else R.string.menu_open_ide)
        }
        menu.add(0, MENU_KEYS, 4, if (prefs.showKeyBar) R.string.menu_hide_keys else R.string.menu_show_keys)
        menu.add(0, MENU_SCREEN, 5, R.string.menu_keep_screen_on).apply {
            isCheckable = true
            isChecked = prefs.keepScreenOn
        }
        menu.add(0, MENU_SETTINGS, 6, R.string.menu_settings)
        menu.add(0, MENU_FORGET, 7, R.string.menu_forget_logins)

        popup.setOnMenuItemClickListener { item ->
            when (item.itemId) {
                MENU_RELOAD -> loadActiveUrl()
                MENU_LARGER -> adjustFontSize(+1)
                MENU_SMALLER -> adjustFontSize(-1)
                MENU_SWITCH -> {
                    prefs.showingIde = !prefs.showingIde
                    loadActiveUrl()
                }
                MENU_KEYS -> {
                    prefs.showKeyBar = !prefs.showKeyBar
                    applyWindowPrefs()
                }
                MENU_SCREEN -> {
                    prefs.keepScreenOn = !prefs.keepScreenOn
                    applyWindowPrefs()
                }
                MENU_SETTINGS -> openSettings()
                MENU_FORGET -> forgetLogins()
            }
            true
        }
        popup.show()
    }

    private fun applyWindowPrefs() {
        if (prefs.keepScreenOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        if (::keyBarScroll.isInitialized) {
            keyBarScroll.visibility = if (prefs.showKeyBar) View.VISIBLE else View.INVISIBLE
        }
    }

    private fun fitSystemBars(root: View) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return
        // Android 15+ is always edge-to-edge and ignores adjustResize, so pad for the
        // system bars and the soft keyboard ourselves (keeps the key row above the keyboard).
        root.setOnApplyWindowInsetsListener { v, insets ->
            val bars = insets.getInsets(WindowInsets.Type.systemBars())
            val ime = insets.getInsets(WindowInsets.Type.ime())
            v.setPadding(bars.left, bars.top, bars.right, maxOf(bars.bottom, ime.bottom))
            WindowInsets.CONSUMED
        }
    }

    // ---------------------------------------------------------------- keys

    private fun onKey(key: Keys.Key) {
        when (key.kind) {
            Keys.Kind.MODIFIER -> {
                if (key.value == "ctrl") ctrl = !ctrl else alt = !alt
                updateModifierViews()
                webView.evaluateJavascript("window.__otter && __otter.setModifiers($ctrl, $alt)", null)
            }
            Keys.Kind.KEY -> webView.evaluateJavascript("!!(window.__otter && __otter.key(${Js.string(key.value)}))") {
                if (!Js.isTrue(it)) nativeKey(key.value)
            }
            Keys.Kind.TEXT -> webView.evaluateJavascript("!!(window.__otter && __otter.text(${Js.string(key.value)}))") {
                if (!Js.isTrue(it)) nativeText(key.value)
            }
        }
    }

    /** Fallback for pages without a ttyd terminal (e.g. code-server): send real key events. */
    private fun nativeKey(name: String) {
        val code = when (name) {
            "esc" -> KeyEvent.KEYCODE_ESCAPE
            "tab" -> KeyEvent.KEYCODE_TAB
            "up" -> KeyEvent.KEYCODE_DPAD_UP
            "down" -> KeyEvent.KEYCODE_DPAD_DOWN
            "left" -> KeyEvent.KEYCODE_DPAD_LEFT
            "right" -> KeyEvent.KEYCODE_DPAD_RIGHT
            "home" -> KeyEvent.KEYCODE_MOVE_HOME
            "end" -> KeyEvent.KEYCODE_MOVE_END
            "pgup" -> KeyEvent.KEYCODE_PAGE_UP
            "pgdn" -> KeyEvent.KEYCODE_PAGE_DOWN
            else -> return
        }
        var meta = 0
        if (ctrl) meta = meta or KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON
        if (alt) meta = meta or KeyEvent.META_ALT_ON or KeyEvent.META_ALT_LEFT_ON
        val now = android.os.SystemClock.uptimeMillis()
        webView.dispatchKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0, meta))
        webView.dispatchKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, code, 0, meta))
        clearModifiers()
    }

    private fun nativeText(chars: String) {
        val events = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).getEvents(chars.toCharArray())
        events?.forEach { webView.dispatchKeyEvent(it) }
        clearModifiers()
    }

    private fun clearModifiers() {
        ctrl = false
        alt = false
        updateModifierViews()
    }

    private fun adjustFontSize(delta: Int) {
        webView.evaluateJavascript("(window.__otter && __otter.adjustFontSize($delta)) || 0") { result ->
            result?.toIntOrNull()?.takeIf { it > 0 }?.let { prefs.fontSize = it }
        }
    }

    // ---------------------------------------------------------------- web

    @SuppressLint("SetJavaScriptEnabled", "JavascriptInterface")
    private fun configureWebView(view: WebView) {
        view.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = true
            setSupportZoom(false)
            builtInZoomControls = false
            textZoom = 100
            safeBrowsingEnabled = true
        }
        CookieManager.getInstance().setAcceptCookie(true)
        view.setBackgroundColor(getColor(R.color.otter_background))
        view.isFocusable = true
        view.isFocusableInTouchMode = true
        view.addJavascriptInterface(
            TerminalBridge { newCtrl, newAlt ->
                runOnUiThread {
                    ctrl = newCtrl
                    alt = newAlt
                    updateModifierViews()
                }
            },
            "OtterAndroid",
        )
        view.webViewClient = OtterWebViewClient()
        view.webChromeClient = object : WebChromeClient() {
            // Links opened from the terminal (window.open) go to the system browser
            // instead of replacing the terminal page.
            override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
                if (!isUserGesture) return false
                val popup = WebView(this@MainActivity)
                popup.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean {
                        openExternally(request.url)
                        v.destroy()
                        return true
                    }
                }
                (resultMsg.obj as WebView.WebViewTransport).webView = popup
                resultMsg.sendToTarget()
                return true
            }
        }
    }

    private fun loadActiveUrl() {
        val url = prefs.activeUrl ?: return openSettings()
        errorView.visibility = View.GONE
        authAttempts.clear()
        loadedUrl = url
        webView.loadUrl(url)
    }

    private fun showError(message: String) {
        errorText.text = message
        errorView.visibility = View.VISIBLE
    }

    private fun openSettings() {
        startActivity(Intent(this, SettingsActivity::class.java))
    }

    private fun openExternally(uri: Uri) {
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
        } catch (e: ActivityNotFoundException) {
            Toast.makeText(this, R.string.error_no_app, Toast.LENGTH_SHORT).show()
        }
    }

    private fun forgetLogins() {
        credentials.clear()
        @Suppress("DEPRECATION")
        WebViewDatabase.getInstance(this).clearHttpAuthUsernamePassword()
        CookieManager.getInstance().removeAllCookies(null)
        CookieManager.getInstance().flush()
        webView.clearCache(true)
        Toast.makeText(this, R.string.logins_forgotten, Toast.LENGTH_SHORT).show()
        loadActiveUrl()
    }

    private fun handleHttpAuth(handler: HttpAuthHandler, host: String) {
        val attempts = authAttempts[host] ?: 0
        val saved = credentials.get(host)
        if (saved != null && attempts == 0) {
            authAttempts[host] = 1
            handler.proceed(saved.username, saved.password)
            return
        }
        if (saved != null) credentials.remove(host) // The saved login was rejected.

        val pad = dp(20)
        val form = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, dp(8), pad, 0)
        }
        if (attempts > 0) {
            form.addView(TextView(this).apply {
                setText(R.string.auth_failed)
                setTextColor(getColor(R.color.otter_error))
            })
        }
        val user = EditText(this).apply {
            setHint(R.string.auth_username)
            setSingleLine()
            setText(saved?.username.orEmpty())
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
        }
        val pass = EditText(this).apply {
            setHint(R.string.auth_password)
            setSingleLine()
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        }
        val remember = CheckBox(this).apply {
            setText(R.string.auth_remember)
            isChecked = true
        }
        form.addView(user)
        form.addView(pass)
        form.addView(remember)

        AlertDialog.Builder(this)
            .setTitle(getString(R.string.auth_title, host))
            .setView(form)
            .setPositiveButton(R.string.auth_login) { _, _ ->
                val credential = CredentialStore.Credential(user.text.toString(), pass.text.toString())
                authAttempts[host] = attempts + 1
                if (remember.isChecked) credentials.put(host, credential)
                handler.proceed(credential.username, credential.password)
            }
            .setNegativeButton(android.R.string.cancel) { _, _ -> handler.cancel() }
            .setOnCancelListener { handler.cancel() }
            .show()
        if (saved == null) user.requestFocus() else pass.requestFocus()
    }

    private inner class OtterWebViewClient : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val uri = request.url
            return when (uri.scheme?.lowercase()) {
                "https" -> false
                "http" -> {
                    Toast.makeText(this@MainActivity, R.string.error_insecure_link, Toast.LENGTH_SHORT).show()
                    true
                }
                else -> {
                    openExternally(uri)
                    true
                }
            }
        }

        override fun onPageFinished(view: WebView, url: String) {
            view.evaluateJavascript(bridgeScript, null)
            if (prefs.fontSize > 0) {
                view.evaluateJavascript("window.__otter && __otter.setFontSize(${prefs.fontSize})", null)
            }
            if (ctrl || alt) view.evaluateJavascript("window.__otter && __otter.setModifiers($ctrl, $alt)", null)
            OtterUrl.hostOf(url)?.let { authAttempts.remove(it) }
            CookieManager.getInstance().flush()
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame) showError(getString(R.string.error_load, error.description))
        }

        @SuppressLint("WebViewClientOnReceivedSslError")
        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
            handler.cancel()
            showError(getString(R.string.error_tls))
        }

        override fun onReceivedHttpAuthRequest(view: WebView, handler: HttpAuthHandler, host: String, realm: String) {
            handleHttpAuth(handler, host)
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            // The WebView renderer crashed or was killed for memory; rebuild the screen
            // (onDestroy removes and destroys the dead WebView).
            recreate()
            return true
        }
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    private companion object {
        const val REPEAT_DELAY_MS = 400L
        const val REPEAT_INTERVAL_MS = 60L

        const val MENU_RELOAD = 1
        const val MENU_LARGER = 2
        const val MENU_SMALLER = 3
        const val MENU_SWITCH = 4
        const val MENU_KEYS = 5
        const val MENU_SCREEN = 6
        const val MENU_SETTINGS = 7
        const val MENU_FORGET = 8
    }
}
