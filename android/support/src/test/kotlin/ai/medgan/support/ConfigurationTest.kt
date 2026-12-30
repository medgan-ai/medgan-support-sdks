package ai.medgan.support

import ai.medgan.support.internal.NavigationDecision
import ai.medgan.support.internal.SupportConfiguration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ConfigurationTest {
    @Test
    fun acceptsHttpsAndAppKeys() {
        val config = SupportConfiguration.validated(" https://Widget.Example.test/ ", " mk_test1234567890 ")
        assertEquals("https://Widget.Example.test", config.widgetBase)
        assertEquals("widget.example.test", config.host)
        assertEquals(TEST_KEY, config.appKey)
        assertEquals("https://Widget.Example.test/v1/app.html", config.pageUrl)
        assertEquals("https://cdn.example.test/support/v1/app.html", testConfiguration("https://cdn.example.test/support").pageUrl)
    }

    @Test
    fun refusesOtherWidgetBases() {
        for (base in listOf("http://widget.example.test", "widget.example.test", "", "https://", "https://user:pw@widget.example.test",
            "https://widget.example.test?x=1", "https://widget.example.test#x", "file:///tmp", "javascript:alert(1)", "http://localhost:8000")) {
            val error = assertThrows(base, IllegalArgumentException::class.java) { SupportConfiguration.validated(base, TEST_KEY) }
            assertEquals("widgetBase must be an https URL, for example https://widget.example.com", error.message)
        }
    }

    @Test
    fun refusesOtherKeys() {
        for (key in listOf("wk_test1234567890", "mk_short", "mk_", "", "mk_has space12345", "mk_" + "a".repeat(62), "mk_\"quote123456")) {
            val error = assertThrows(key, IllegalArgumentException::class.java) { SupportConfiguration.validated("https://widget.example.test", key) }
            assertEquals("appKey must be an app key that starts with mk_", error.message)
        }
    }

    @Test
    fun tokenIsCarriedOnlyWhenTheKeyIsUnchanged() {
        val first = testConfiguration()
        assertTrue(testConfiguration("https://widget2.example.test").carriesTokenFrom(first))
        val other = SupportConfiguration.validated("https://widget.example.test", "mk_other1234567890")
        assertFalse(other.carriesTokenFrom(first))
        assertFalse(first.carriesTokenFrom(other))
    }

    @Test
    fun languageCodes() {
        assertEquals(SupportLanguage.AR, SupportLanguage.fromCode("ar-EG"))
        assertEquals(SupportLanguage.EN, SupportLanguage.fromCode("fr"))
        assertEquals(SupportLanguage.EN, SupportLanguage.fromCode(null))
    }

    @Test
    fun explicitDefaultPortIsTheSameOrigin() {
        val explicit = testConfiguration("https://widget.example.test:443")
        assertEquals(-1, explicit.port)
        for (url in listOf("https://widget.example.test/v1/app.html", "https://widget.example.test:443/v1/app.html")) {
            assertEquals(url, NavigationDecision.ALLOW, NavigationDecision.decide(url, explicit, userInitiated = false, mainFrame = true))
            assertTrue(url, NavigationDecision.isWidgetPage(url, explicit))
        }
        val custom = testConfiguration("https://widget.example.test:8443")
        assertEquals(8443, custom.port)
        assertTrue(NavigationDecision.isWidgetPage("https://widget.example.test:8443/x", custom))
        assertFalse(NavigationDecision.isWidgetPage("https://widget.example.test/x", custom))
    }
}
