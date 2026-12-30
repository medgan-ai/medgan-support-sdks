package ai.medgan.support.internal

import ai.medgan.support.SupportLanguage
import java.lang.ref.WeakReference

/** What one loaded chat page knows, so the core only sends what changed. */
internal data class PageState(
    var ready: Boolean = false,
    var opened: Boolean = false,
    var token: String? = null,
    var language: SupportLanguage = SupportLanguage.EN,
)

/** A chat page the core can talk to (the WebView, or a fake in tests). */
internal interface SupportPage {
    var state: PageState
    fun post(message: HostMessage)
}

/** Most waiting messages kept while no page is ready; the oldest are dropped first. */
internal const val MAX_QUEUED_SENDS = 5

/**
 * The configured SDK: the workspace, who is chatting, the language and the messages waiting for
 * the page. Main thread only: [ai.medgan.support.MedGANSupport] moves calls there.
 */
internal class SupportCore(
    val configuration: SupportConfiguration,
    store: SecureStore,
    language: SupportLanguage? = null,
    private val version: String,
    random: () -> String = IdentityStore::randomHex,
    private val deviceLanguage: () -> SupportLanguage = { SupportLanguage.fromCode(java.util.Locale.getDefault().language) },
) {
    private val identity = IdentityStore(store, configuration.slot, random)

    var token: String? = null
        private set
    var languageOverride: SupportLanguage? = language
        private set

    /** A logout to replay on the next ready page: its stored conversation may be the customer's. */
    var pendingLogout = false
        private set

    /** The token the pages were last told about; [knownTokenSet] is false before the first page. */
    private var knownToken: String? = null
    private var knownTokenSet = false
    private val queuedSends = mutableListOf<String>()
    private var pageRef: WeakReference<SupportPage>? = null

    /**
     * Creates and saves the anonymous id now, so the Keystore key generation and the disk write
     * happen off the main thread instead of when the first page asks for `init`. Safe from any
     * thread: the identity store is synchronized.
     */
    fun warmUp() {
        runCatching { anonymousId }
    }

    /** The queued texts as they wait for a ready page. */
    internal val queued: List<String> get() = queuedSends.toList()

    val language: SupportLanguage get() = languageOverride ?: deviceLanguage()
    val anonymousId: String get() = identity.anonymousId
    internal val page: SupportPage? get() = pageRef?.get()

    fun setLanguage(language: SupportLanguage?) {
        languageOverride = language
        sync()
    }

    fun identify(newToken: String) {
        val trimmed = newToken.trim()
        if (trimmed.isEmpty() || trimmed.length >= 8192) return
        token = trimmed
        sync()
    }

    fun logout() {
        token = null
        pendingLogout = true
        // Texts waiting for a page were written for the customer who signed out.
        queuedSends.clear()
        // A page loaded after this starts anonymous: only a sign-in is carried across pages.
        knownToken = null
        knownTokenSet = true
        sync()
    }

    /** Asks on the user's behalf; waits for a ready page if none is showing. */
    fun send(text: String) {
        if (text.isBlank() || text.length > 4000) return
        queuedSends += text
        while (queuedSends.size > MAX_QUEUED_SENDS) queuedSends.removeAt(0)
        sync()
    }

    /**
     * The page's `loaded`: it is the current page now, and gets `init`. A page loaded after another
     * starts with the token the earlier page had, so a sign-in in between still hands the
     * anonymous conversation over (as `identify`, once it is ready).
     */
    fun initMessage(page: SupportPage): HostMessage {
        val startToken = if (knownTokenSet) knownToken else token
        knownToken = startToken
        knownTokenSet = true
        page.state = PageState(ready = false, opened = false, token = startToken, language = language)
        pageRef = WeakReference(page)
        return HostMessage.Init(configuration.appKey, version, language, anonymousId, startToken)
    }

    /** The page's `ready`: send what it is missing. */
    fun pageReady(page: SupportPage) {
        page.state.ready = true
        if (!page.state.opened) {
            page.state.opened = true
            page.post(HostMessage.Open)
        }
        if (this.page == null) pageRef = WeakReference(page)
        sync()
    }

    fun pageGone(page: SupportPage) {
        page.state.ready = false
        if (this.page === page) pageRef = null
    }

    /** Brings the current page up to date: logout, sign-in, language, then waiting messages. */
    fun sync() {
        val page = page ?: return
        if (!page.state.ready) return
        if (pendingLogout) {
            pendingLogout = false
            page.post(HostMessage.Logout)
            page.state.token = null
        }
        if (page.state.token != token) {
            page.post(token?.let { HostMessage.Identify(it) } ?: HostMessage.Logout)
            page.state.token = token
        }
        knownToken = token
        knownTokenSet = true
        if (page.state.language != language) {
            page.post(HostMessage.Language(language))
            page.state.language = language
        }
        val sends = queuedSends.toList()
        queuedSends.clear()
        sends.forEach { page.post(HostMessage.Send(it)) }
    }
}
