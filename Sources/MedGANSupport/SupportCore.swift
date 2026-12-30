import Foundation

/// What one loaded chat page knows, so the core only sends what changed.
struct PageState: Equatable {
    var ready = false
    var opened = false
    var token: String?
    var language: SupportLanguage = .en
}

/// A chat page the core can talk to (the WebView, or a fake in tests).
@MainActor
protocol SupportPage: AnyObject {
    var state: PageState { get set }
    func post(_ message: HostMessage)
}

/// The configured SDK: the workspace, who is chatting, the language and the messages waiting
/// for the page. `MedGANSupport` drives it; the chat screen connects its page to it.
@MainActor
final class SupportCore {
    static var shared: SupportCore?

    let configuration: SupportConfiguration
    private let identity: IdentityStore

    private(set) var token: String?
    private(set) var languageOverride: SupportLanguage?
    /// A logout to replay on the next page that becomes ready: its stored conversation may
    /// belong to the customer who signed out.
    private(set) var pendingLogout = false
    /// The token the pages were last told about (nil before the first page in this launch).
    private var knownToken: String??
    private(set) var queuedSends: [String] = []
    /// Most waiting messages kept while no page is ready; the oldest are dropped first.
    static let maxQueuedSends = 5
    /// The page messages go to: the chat screen that loaded last.
    private(set) weak var page: SupportPage?

    init(configuration: SupportConfiguration, store: SecureStore, language: SupportLanguage? = nil, random: @escaping () -> String = IdentityStore.randomHex) {
        self.configuration = configuration
        identity = IdentityStore(store: store, slot: configuration.slot, random: random)
        languageOverride = language
    }

    var language: SupportLanguage { languageOverride ?? .detect() }

    var anonymousId: String { identity.anonymousId }

    // MARK: - From the app

    func setLanguage(_ language: SupportLanguage?) {
        languageOverride = language
        sync()
    }

    func identify(_ newToken: String) {
        let trimmed = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 8192 else { return }
        token = trimmed
        sync()
    }

    func logout() {
        token = nil
        pendingLogout = true
        // Texts waiting for a page were written for the customer who signed out.
        queuedSends.removeAll()
        // A page loaded after this starts anonymous: only a sign-in is carried across pages.
        knownToken = .some(nil)
        sync()
    }

    /// Asks on the user's behalf; waits for a ready page if none is showing.
    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.count <= 4000 else { return }
        queuedSends.append(text)
        if queuedSends.count > Self.maxQueuedSends { queuedSends.removeFirst(queuedSends.count - Self.maxQueuedSends) }
        sync()
    }

    // MARK: - From the page

    /// The page's `loaded`: it is the current page now, and gets `init`. A page loaded after
    /// another one starts with the token the earlier page had, so a sign-in in between still
    /// hands the anonymous conversation over (as `identify`, once it is ready).
    func initMessage(for page: SupportPage) -> HostMessage {
        let startToken = knownToken ?? token
        knownToken = .some(startToken)
        page.state = PageState(ready: false, opened: false, token: startToken, language: language)
        self.page = page
        return .initialize(key: configuration.appKey, version: MedGANSupport.version, lang: language, anonymousId: anonymousId, token: startToken)
    }

    /// The page's `ready`: send what it is missing.
    func pageReady(_ page: SupportPage) {
        page.state.ready = true
        if !page.state.opened {
            page.state.opened = true
            page.post(.open)
        }
        if self.page === page || self.page == nil { self.page = page }
        sync()
    }

    func pageGone(_ page: SupportPage) {
        page.state.ready = false
        if self.page === page { self.page = nil }
    }

    /// Brings the current page up to date: logout, sign-in, language, then waiting messages.
    func sync() {
        guard let page, page.state.ready else { return }
        if pendingLogout {
            pendingLogout = false
            page.post(.logout)
            page.state.token = nil
        }
        if page.state.token != token {
            page.post(token.map { .identify(token: $0) } ?? .logout)
            page.state.token = token
        }
        knownToken = .some(token)
        if page.state.language != language {
            page.post(.language(language))
            page.state.language = language
        }
        let sends = queuedSends
        queuedSends.removeAll()
        for text in sends { page.post(.send(text: text)) }
    }
}
