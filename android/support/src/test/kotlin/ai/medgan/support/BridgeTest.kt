package ai.medgan.support

import ai.medgan.support.internal.HostMessage
import ai.medgan.support.internal.NavigationDecision
import ai.medgan.support.internal.PageMessage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BridgeTest {
    @Test
    fun initPayload() {
        val body = payloadOf(HostMessage.Init(TEST_KEY, "1.0.0", SupportLanguage.AR, TEST_ANONYMOUS, "jwt.token").script())
        assertEquals(1, body.getInt("v"))
        assertEquals("init", body.getString("type"))
        assertEquals(TEST_KEY, body.getString("key"))
        assertEquals("android", body.getString("platform"))
        assertEquals("1.0.0", body.getString("version"))
        assertEquals("ar", body.getString("lang"))
        assertEquals(TEST_ANONYMOUS, body.getString("anonymousId"))
        assertEquals("jwt.token", body.getString("token"))

        val anonymous = payloadOf(HostMessage.Init(TEST_KEY, "1.0.0", SupportLanguage.EN, TEST_ANONYMOUS, null).script())
        assertFalse("no token key for an anonymous visitor", anonymous.has("token"))
    }

    @Test
    fun identifyLogoutLanguageOpenPayloads() {
        val identify = payloadOf(HostMessage.Identify("a\"b").script())
        assertEquals("identify", identify.getString("type"))
        assertEquals("a\"b", identify.getString("token"))
        assertEquals("logout", payloadOf(HostMessage.Logout.script()).getString("type"))
        assertEquals("open", payloadOf(HostMessage.Open.script()).getString("type"))
        val language = payloadOf(HostMessage.Language(SupportLanguage.AR).script())
        assertEquals("language", language.getString("type"))
        assertEquals("ar", language.getString("lang"))
    }

    @Test
    fun sendTextStaysData() {
        val tricky = listOf(
            "He said \"refund\" and 'now'",
            "line one\nline two\r\n\ttab",
            "كم تستغرق المبالغ المستردة؟",
            "</script><script>alert(1)</script>",
            "back\\slash   sep   end",
            "\"); alert(1); (\"",
        )
        for (text in tricky) {
            val script = HostMessage.Send(text).script()
            assertEquals(text, payloadOf(script).getString("text"))
            assertFalse("no raw newline", script.contains('\n') || script.contains('\r'))
            assertFalse(script.contains(' ') || script.contains(' '))
            assertFalse("</ is escaped", script.contains("</script>"))
            // The argument is one JS string literal: no unescaped quote ends it early.
            val literal = script.substring(PREFIX.length, script.length - 2)
            assertTrue(literal.startsWith("\"") && literal.endsWith("\""))
            val inner = literal.substring(1, literal.length - 1)
            assertFalse("an unescaped quote in $inner", Regex("(?<!\\\\)(\\\\\\\\)*\"").containsMatchIn(inner))
        }
    }

    @Test
    fun pageMessages() {
        assertEquals(PageMessage.Loaded, PageMessage.parse("""{"v":1,"type":"loaded"}"""))
        assertEquals(PageMessage.Ready, PageMessage.parse("""{"v":1,"type":"ready","launcher":{"label":"Help"}}"""))
        assertEquals(PageMessage.Unavailable("invalid_key"), PageMessage.parse("""{"v":1,"type":"unavailable","code":"invalid_key"}"""))
        assertEquals(PageMessage.Close, PageMessage.parse("""{"v":1,"type":"close"}"""))
        assertEquals(PageMessage.Event(SupportEvent.Message), PageMessage.parse("""{"v":1,"type":"event","name":"message"}"""))
        assertEquals(PageMessage.Event(SupportEvent.Escalated), PageMessage.parse("""{"v":1,"type":"event","name":"escalated"}"""))
        assertEquals(PageMessage.Event(SupportEvent.Identified), PageMessage.parse("""{"v":1,"type":"event","name":"identified"}"""))
        assertNull(PageMessage.parse("""{"v":2,"type":"close"}"""))
        assertNull(PageMessage.parse("""{"v":"1","type":"close"}"""))
        assertNull(PageMessage.parse("""{"type":"close"}"""))
        assertNull(PageMessage.parse("""{"v":1,"type":"event","name":"other"}"""))
        assertNull(PageMessage.parse("""{"v":1,"type":"init"}"""))
        assertNull(PageMessage.parse("not json"))
        assertNull(PageMessage.parse("[1,2]"))
        assertNull(PageMessage.parse(null))
    }

    @Test
    fun navigationPolicy() {
        val config = testConfiguration()
        fun decide(url: String?, user: Boolean = false, main: Boolean = true) = NavigationDecision.decide(url, config, user, main)
        assertEquals(NavigationDecision.ALLOW, decide("https://widget.example.test/v1/app.html"))
        assertEquals(NavigationDecision.ALLOW, decide("https://WIDGET.example.test/releases/1.3.0/app.html"))
        assertEquals(NavigationDecision.CANCEL, decide("http://widget.example.test/v1/app.html"))
        assertEquals(NavigationDecision.CANCEL, decide("https://widget.example.test:8443/v1/app.html"))
        assertEquals(NavigationDecision.CANCEL, decide("https://widget.example.test/v1/app.html", main = false))
        assertEquals(NavigationDecision.CANCEL, decide("https://evil.example.test/"))
        assertEquals(NavigationDecision.CANCEL, decide("https://widget.example.test.evil.test/"))
        assertEquals(NavigationDecision.OPEN_EXTERNALLY, decide("https://example.com/refunds", user = true))
        assertEquals(NavigationDecision.OPEN_EXTERNALLY, decide("http://example.com/refunds", user = true))
        assertEquals(NavigationDecision.CANCEL, decide("https://example.com/refunds", user = false))
        assertEquals(NavigationDecision.CANCEL, decide("file:///etc/passwd", user = true))
        assertEquals(NavigationDecision.CANCEL, decide("content://x/y", user = true))
        assertEquals(NavigationDecision.CANCEL, decide("javascript:alert(1)", user = true))
        assertEquals(NavigationDecision.CANCEL, decide("intent://x#Intent;end", user = true))
        assertEquals(NavigationDecision.CANCEL, decide(null, user = true))
        assertEquals(NavigationDecision.CANCEL, decide("not a url", user = true))
        assertTrue(NavigationDecision.isWidgetPage("https://widget.example.test/v1/app.html", config))
        assertFalse(NavigationDecision.isWidgetPage("https://other.example.test/v1/app.html", config))
        assertFalse(NavigationDecision.isWidgetPage(null, config))
    }
}
