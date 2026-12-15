package io.github.adityatummuri.otter

/** The extra-key row shown above the soft keyboard. */
object Keys {
    enum class Kind { MODIFIER, KEY, TEXT }

    /**
     * @param value for MODIFIER: "ctrl"/"alt"; for KEY: a name understood by otter-bridge.js;
     *              for TEXT: the literal characters to type.
     */
    data class Key(
        val label: String,
        val kind: Kind,
        val value: String,
        val description: String,
        val repeats: Boolean = false,
    )

    /** Key names handled by otter-bridge.js `__otter.key(name)`. */
    val NAMED_KEYS = setOf("esc", "tab", "up", "down", "left", "right", "home", "end", "pgup", "pgdn")

    val DEFAULT: List<Key> = listOf(
        Key("Esc", Kind.KEY, "esc", "Escape"),
        Key("Ctrl", Kind.MODIFIER, "ctrl", "Control modifier"),
        Key("Alt", Kind.MODIFIER, "alt", "Alt modifier"),
        Key("Tab", Kind.KEY, "tab", "Tab"),
        Key("←", Kind.KEY, "left", "Left arrow", repeats = true),
        Key("↓", Kind.KEY, "down", "Down arrow", repeats = true),
        Key("↑", Kind.KEY, "up", "Up arrow", repeats = true),
        Key("→", Kind.KEY, "right", "Right arrow", repeats = true),
        Key("Home", Kind.KEY, "home", "Home"),
        Key("End", Kind.KEY, "end", "End"),
        Key("PgUp", Kind.KEY, "pgup", "Page up"),
        Key("PgDn", Kind.KEY, "pgdn", "Page down"),
        Key("|", Kind.TEXT, "|", "Pipe"),
        Key("~", Kind.TEXT, "~", "Tilde"),
        Key("/", Kind.TEXT, "/", "Slash"),
        Key("-", Kind.TEXT, "-", "Dash"),
    )
}
