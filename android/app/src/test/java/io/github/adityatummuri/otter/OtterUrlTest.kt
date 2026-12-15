package io.github.adityatummuri.otter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class OtterUrlTest {
    private fun ok(input: String) = (OtterUrl.normalize(input) as OtterUrl.Result.Ok).url
    private fun error(input: String) = (OtterUrl.normalize(input) as OtterUrl.Result.Error).reason

    @Test
    fun addsHttpsAndTrailingSlashToBareHost() {
        assertEquals("https://term.example.com/", ok("  term.example.com  "))
    }

    @Test
    fun keepsQuickTunnelUrls() {
        assertEquals(
            "https://grove-salon-firefox-poems.trycloudflare.com/",
            ok("https://grove-salon-firefox-poems.trycloudflare.com"),
        )
    }

    @Test
    fun lowercasesHostAndDropsDefaultPort() {
        assertEquals("https://term.example.com/x?y=1", ok("HTTPS://Term.Example.COM:443/x?y=1"))
    }

    @Test
    fun keepsNonDefaultPort() {
        assertEquals("https://term.example.com:8443/", ok("https://term.example.com:8443"))
    }

    @Test
    fun rejectsPlainHttp() {
        assertEquals(OtterUrl.Reason.NOT_HTTPS, error("http://term.example.com"))
    }

    @Test
    fun rejectsOtherSchemes() {
        assertEquals(OtterUrl.Reason.NOT_HTTPS, error("javascript://alert(1)"))
        assertEquals(OtterUrl.Reason.NOT_HTTPS, error("file:///etc/passwd"))
    }

    @Test
    fun rejectsEmbeddedCredentials() {
        assertEquals(OtterUrl.Reason.HAS_CREDENTIALS, error("https://otter:secret@term.example.com"))
    }

    @Test
    fun rejectsEmptyAndGarbage() {
        assertEquals(OtterUrl.Reason.EMPTY, error("   "))
        assertEquals(OtterUrl.Reason.INVALID, error("https://exa mple.com"))
        assertEquals(OtterUrl.Reason.NO_HOST, error("https:///path-only"))
    }

    @Test
    fun hostOfHandlesBadInput() {
        assertEquals("term.example.com", OtterUrl.hostOf("https://Term.Example.com/x"))
        assertNull(OtterUrl.hostOf("not a url"))
    }
}
