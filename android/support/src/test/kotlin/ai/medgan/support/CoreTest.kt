package ai.medgan.support

import ai.medgan.support.internal.HostMessage
import ai.medgan.support.internal.MemoryStore
import ai.medgan.support.internal.SupportCore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreTest {
    private fun core(language: SupportLanguage? = SupportLanguage.EN, device: SupportLanguage = SupportLanguage.EN) =
        SupportCore(testConfiguration(), MemoryStore(), language, "1.0.0", random = { TEST_ANONYMOUS }, deviceLanguage = { device })

    @Test
    fun initThenOpenAfterReady() {
        val core = core()
        val page = FakePage()
        assertEquals(HostMessage.Init(TEST_KEY, "1.0.0", SupportLanguage.EN, TEST_ANONYMOUS, null), core.initMessage(page))
        core.pageReady(page)
        assertEquals(listOf(HostMessage.Open), page.sent)
        core.pageReady(page) // the page says ready again after a language change
        assertEquals(listOf(HostMessage.Open), page.sent)
    }

    @Test
    fun tokenKnownBeforeTheFirstPageGoesInInit() {
        val core = core()
        core.identify(" jwt.token ")
        val page = FakePage()
        assertEquals(HostMessage.Init(TEST_KEY, "1.0.0", SupportLanguage.EN, TEST_ANONYMOUS, "jwt.token"), core.initMessage(page))
        core.pageReady(page)
        assertEquals("no second identify", listOf(HostMessage.Open), page.sent)
    }

    @Test
    fun messagesWaitForReadyAndGoInOrder() {
        val core = core()
        val page = FakePage()
        core.initMessage(page)
        core.send("first")
        core.identify("jwt.token")
        core.setLanguage(SupportLanguage.AR)
        assertTrue("nothing before ready", page.sent.isEmpty())
        core.pageReady(page)
        assertEquals(
            listOf(HostMessage.Open, HostMessage.Identify("jwt.token"), HostMessage.Language(SupportLanguage.AR), HostMessage.Send("first")),
            page.sent,
        )
        core.send("  ")
        core.send("x".repeat(4001))
        assertEquals("blank and too long are dropped", 4, page.sent.size)
    }

    @Test
    fun signInBetweenPagesIsAHandOver() {
        val core = core()
        val first = FakePage()
        core.initMessage(first)
        core.pageReady(first)
        core.pageGone(first)
        core.identify("jwt.token") // no page showing
        val second = FakePage()
        val init = core.initMessage(second) as HostMessage.Init
        assertNull("the new page starts where the last one was", init.token)
        core.pageReady(second)
        assertEquals(listOf(HostMessage.Open, HostMessage.Identify("jwt.token")), second.sent)
    }

    @Test
    fun logoutWithoutAPageIsReplayed() {
        val core = core()
        core.logout()
        val page = FakePage()
        core.initMessage(page)
        core.pageReady(page)
        assertEquals("the stored conversation may be the customer's", listOf(HostMessage.Open, HostMessage.Logout), page.sent)
        core.pageReady(page)
        assertEquals(listOf(HostMessage.Open, HostMessage.Logout), page.sent)
    }

    @Test
    fun logoutAndSignInWhileShowing() {
        val core = core()
        val page = FakePage()
        core.initMessage(page)
        core.pageReady(page)
        core.identify("a")
        core.identify("a")
        core.logout()
        core.identify("b")
        assertEquals(listOf(HostMessage.Open, HostMessage.Identify("a"), HostMessage.Logout, HostMessage.Identify("b")), page.sent)
    }

    @Test
    fun languageNullFollowsTheDevice() {
        val core = core(language = SupportLanguage.AR, device = SupportLanguage.EN)
        val page = FakePage()
        core.initMessage(page)
        core.pageReady(page)
        core.setLanguage(null)
        assertEquals(SupportLanguage.EN, core.language)
        assertEquals(listOf(HostMessage.Open, HostMessage.Language(SupportLanguage.EN)), page.sent)
    }

    @Test
    fun onlyTheLatestPageGetsMessages() {
        val core = core()
        val old = FakePage()
        core.initMessage(old)
        core.pageReady(old)
        val fresh = FakePage()
        core.initMessage(fresh)
        core.pageReady(fresh)
        core.send("hi")
        assertEquals(listOf(HostMessage.Open), old.sent)
        assertEquals(listOf(HostMessage.Open, HostMessage.Send("hi")), fresh.sent)
    }

    @Test
    fun aPageAfterLogoutStartsAnonymous() {
        val core = core()
        core.identify("jwt.token")
        val first = FakePage()
        assertEquals("jwt.token", (core.initMessage(first) as HostMessage.Init).token)
        core.pageReady(first)
        core.pageGone(first)
        core.logout() // no page showing
        val second = FakePage()
        assertNull("the signed-out token never reaches a new page", (core.initMessage(second) as HostMessage.Init).token)
        core.pageReady(second)
        assertEquals("and its stored conversation is reset", listOf(HostMessage.Open, HostMessage.Logout), second.sent)
    }

    @Test
    fun logoutWhileShowingThenANewPageStartsAnonymous() {
        val core = core()
        core.identify("jwt.token")
        val first = FakePage()
        core.initMessage(first)
        core.pageReady(first)
        core.logout()
        assertEquals(listOf(HostMessage.Open, HostMessage.Logout), first.sent)
        core.pageGone(first)
        val second = FakePage()
        assertNull((core.initMessage(second) as HostMessage.Init).token)
        core.pageReady(second)
        assertEquals(listOf(HostMessage.Open), second.sent)
    }

    @Test
    fun logoutDropsTextsWaitingForAPage() {
        val core = core()
        core.identify("jwt.a")
        core.send("Ask about order 4471") // no page showing yet
        assertEquals(listOf("Ask about order 4471"), core.queued)
        core.logout()
        assertEquals("the signed-out customer's text must not reach the next customer", emptyList<String>(), core.queued)
        val page = FakePage()
        core.initMessage(page)
        core.pageReady(page)
        assertEquals("no send after the logout", listOf(HostMessage.Open, HostMessage.Logout), page.sent)
        core.send("after")
        assertEquals("texts sent after the logout still go", HostMessage.Send("after"), page.sent.last())
    }

    @Test
    fun waitingTextsAreCappedOldestFirst() {
        val core = core()
        for (i in 1..8) core.send("q$i")
        assertEquals(listOf("q4", "q5", "q6", "q7", "q8"), core.queued)
        val page = FakePage()
        core.initMessage(page)
        core.pageReady(page)
        assertEquals(listOf<HostMessage>(HostMessage.Open) + (4..8).map { HostMessage.Send("q$it") }, page.sent)
    }

    @Test
    fun warmUpSavesTheAnonymousIdOnce() {
        val store = MemoryStore()
        val core = SupportCore(testConfiguration(), store, SupportLanguage.EN, "1.0.0", random = { TEST_ANONYMOUS })
        assertNull(store.read("mgs.${testConfiguration().slot}.anon"))
        core.warmUp()
        assertEquals(TEST_ANONYMOUS, store.read("mgs.${testConfiguration().slot}.anon"))
        assertEquals(TEST_ANONYMOUS, core.anonymousId)
    }

    @Test
    fun warmUpSurvivesAFailingStore() {
        SupportCore(testConfiguration(), FailingStore(), SupportLanguage.EN, "1.0.0", random = { TEST_ANONYMOUS }).warmUp()
    }
}
