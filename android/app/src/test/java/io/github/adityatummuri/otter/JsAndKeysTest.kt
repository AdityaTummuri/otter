package io.github.adityatummuri.otter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class JsAndKeysTest {
    @Test
    fun quotesPlainText() {
        assertEquals("\"esc\"", Js.string("esc"))
    }

    @Test
    fun escapesQuotesBackslashesAndControlChars() {
        assertEquals("\"a\\\"b\\\\c\\n\\t\\u001b\"", Js.string("a\"b\\c\n\t\u001b"))
    }

    @Test
    fun escapesScriptBreakingCharacters() {
        assertEquals("\"\\u003c\\u002fscript\\u003e \\u2028\"", Js.string("</script> \u2028"))
    }

    @Test
    fun parsesEvaluateJavascriptResults() {
        assertTrue(Js.isTrue("true"))
        assertFalse(Js.isTrue("false"))
        assertFalse(Js.isTrue("null"))
        assertFalse(Js.isTrue(null))
    }

    @Test
    fun everyNamedKeyIsHandledByTheBridge() {
        Keys.DEFAULT.filter { it.kind == Keys.Kind.KEY }.forEach {
            assertTrue("unknown key ${it.value}", it.value in Keys.NAMED_KEYS)
        }
    }

    @Test
    fun keyLabelsAreUniqueAndDescribed() {
        assertEquals(Keys.DEFAULT.size, Keys.DEFAULT.map { it.label }.toSet().size)
        Keys.DEFAULT.forEach { assertTrue(it.description.isNotBlank()) }
    }

    @Test
    fun modifiersAreCtrlAndAlt() {
        assertEquals(
            setOf("ctrl", "alt"),
            Keys.DEFAULT.filter { it.kind == Keys.Kind.MODIFIER }.map { it.value }.toSet(),
        )
    }
}
