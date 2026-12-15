package io.github.adityatummuri.otter

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

class SettingsActivity : Activity() {
    private lateinit var prefs: Prefs
    private lateinit var terminalInput: EditText
    private lateinit var ideInput: EditText
    private lateinit var keepScreenOn: CheckBox
    private lateinit var errorText: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = Prefs(this)

        val pad = dp(20)
        val form = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, pad, pad, pad)
        }

        form.addView(TextView(this).apply {
            setText(R.string.settings_title)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 24f)
            setTextColor(getColor(R.color.otter_key_text))
        })
        form.addView(TextView(this).apply {
            setText(R.string.settings_intro)
            setTextColor(getColor(R.color.otter_key_text))
            setPadding(0, dp(8), 0, dp(16))
        })

        terminalInput = urlField(R.string.settings_terminal_url, "https://term.example.com", prefs.terminalUrl)
        form.addView(label(R.string.settings_terminal_url))
        form.addView(terminalInput)

        ideInput = urlField(R.string.settings_ide_url, getString(R.string.settings_ide_hint), prefs.ideUrl)
        ideInput.imeOptions = EditorInfo.IME_ACTION_DONE
        form.addView(label(R.string.settings_ide_url))
        form.addView(ideInput)

        keepScreenOn = CheckBox(this).apply {
            setText(R.string.settings_keep_screen_on)
            setTextColor(getColor(R.color.otter_key_text))
            isChecked = prefs.keepScreenOn
        }
        form.addView(keepScreenOn, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(12) })

        errorText = TextView(this).apply {
            setTextColor(getColor(R.color.otter_error))
            setPadding(0, dp(12), 0, 0)
        }
        form.addView(errorText)

        form.addView(Button(this).apply {
            setText(R.string.settings_save)
            setOnClickListener { save() }
        }, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(16) })

        val scroll = ScrollView(this).apply {
            isFillViewport = true
            addView(form)
        }
        setContentView(scroll)
        fitSystemBars(scroll)
    }

    private fun save() {
        val terminal = when (val result = OtterUrl.normalize(terminalInput.text.toString())) {
            is OtterUrl.Result.Ok -> result.url
            is OtterUrl.Result.Error -> return showError(terminalInput, result.reason)
        }
        val ideRaw = ideInput.text.toString()
        val ide = if (ideRaw.isBlank()) {
            null
        } else {
            when (val result = OtterUrl.normalize(ideRaw)) {
                is OtterUrl.Result.Ok -> result.url
                is OtterUrl.Result.Error -> return showError(ideInput, result.reason)
            }
        }

        prefs.terminalUrl = terminal
        prefs.ideUrl = ide
        if (ide == null) prefs.showingIde = false
        prefs.keepScreenOn = keepScreenOn.isChecked

        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
        finish()
    }

    private fun showError(field: EditText, reason: OtterUrl.Reason) {
        val message = getString(
            when (reason) {
                OtterUrl.Reason.EMPTY -> R.string.url_error_empty
                OtterUrl.Reason.INVALID -> R.string.url_error_invalid
                OtterUrl.Reason.NOT_HTTPS -> R.string.url_error_not_https
                OtterUrl.Reason.NO_HOST -> R.string.url_error_no_host
                OtterUrl.Reason.HAS_CREDENTIALS -> R.string.url_error_credentials
            },
        )
        errorText.text = message
        field.requestFocus()
    }

    private fun label(text: Int) = TextView(this).apply {
        setText(text)
        setTextColor(getColor(R.color.otter_accent))
        setPadding(0, dp(12), 0, 0)
    }

    private fun urlField(description: Int, hintText: String, value: String?) = EditText(this).apply {
        hint = hintText
        contentDescription = getString(description)
        setText(value.orEmpty())
        setSingleLine()
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        imeOptions = EditorInfo.IME_ACTION_NEXT
        setTextColor(getColor(R.color.otter_key_text))
        setHintTextColor(getColor(R.color.otter_key))
        gravity = Gravity.CENTER_VERTICAL
    }

    private fun fitSystemBars(view: ScrollView) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return
        // Android 15+ draws apps edge-to-edge; keep the form clear of the bars and keyboard.
        view.setOnApplyWindowInsetsListener { v, insets ->
            val bars = insets.getInsets(WindowInsets.Type.systemBars())
            val ime = insets.getInsets(WindowInsets.Type.ime())
            v.setPadding(bars.left, bars.top, bars.right, maxOf(bars.bottom, ime.bottom))
            WindowInsets.CONSUMED
        }
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
}
