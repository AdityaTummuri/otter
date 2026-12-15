package io.github.adityatummuri.otter

/** Helpers for building JavaScript snippets passed to WebView.evaluateJavascript. */
object Js {
    /** Quote [value] as a JavaScript string literal (safe for any input, including control chars). */
    fun string(value: String): String {
        val out = StringBuilder(value.length + 2)
        out.append('"')
        for (ch in value) {
            when {
                ch == '"' -> out.append("\\\"")
                ch == '\\' -> out.append("\\\\")
                ch == '\n' -> out.append("\\n")
                ch == '\r' -> out.append("\\r")
                ch == '\t' -> out.append("\\t")
                // < and / are escaped too so the literal can never close a <script> context.
                ch < ' ' || ch == '\u2028' || ch == '\u2029' || ch == '<' || ch == '/' ->
                    out.append("\\u").append(ch.code.toString(16).padStart(4, '0'))
                else -> out.append(ch)
            }
        }
        out.append('"')
        return out.toString()
    }

    /** Parse the JSON-encoded result that evaluateJavascript hands to its callback. */
    fun isTrue(result: String?): Boolean = result == "true"
}
