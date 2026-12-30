#if canImport(UIKit)
import UIKit
import WebKit

/// Forwards script messages to a weakly held target: WKUserContentController keeps its
/// handlers strongly, and the target owns the WebView, so a direct handler would never be freed.
final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// The chat screen's view: a WKWebView showing `{widgetBase}/v1/app.html`, a spinner until the
/// chat is ready, and a native message when it is unavailable.
@MainActor
final class ChatWebView: UIView, SupportPage, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static let handlerName = "medgan"

    var onClose: (() -> Void)? {
        didSet { closeButton.isHidden = onClose == nil }
    }

    var state = PageState()

    private let core: SupportCore?
    private var webView: WKWebView?
    private let spinner = UIActivityIndicatorView(style: .large)
    private let problem = UIStackView()
    private let problemLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let watchdog = LoadWatchdog()
    private var reloads = ReloadBudget()

    init(core: SupportCore?, onClose: (() -> Void)?) {
        self.core = core
        self.onClose = onClose
        super.init(frame: .zero)
        backgroundColor = .systemBackground
        accessibilityIdentifier = "support.chat"
        buildProblemView()
        guard let core else {
            showProblem(Strings.text(.notConfigured, SupportLanguage.detect()), retry: false)
            return
        }
        let webView = makeWebView()
        self.webView = webView
        webView.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(webView, at: 0)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        load(core)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use ChatWebView(core:onClose:)")
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Persistent default storage: the page keeps its session id there between launches.
        configuration.websiteDataStore = .default()
        configuration.userContentController.add(WeakScriptMessageHandler(self), name: Self.handlerName)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = false
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        return webView
    }

    private func load(_ core: SupportCore) {
        hideProblem()
        spinner.startAnimating()
        state = PageState()
        // A page that loads but never says `ready` ends in the retry message, not a spinner.
        watchdog.start { [weak self] in self?.fail(code: "timeout") }
        webView?.load(URLRequest(url: core.configuration.pageURL))
    }

    // MARK: - SupportPage

    func post(_ message: HostMessage) {
        webView?.evaluateJavaScript(message.script, completionHandler: nil)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let core, message.name == Self.handlerName, message.frameInfo.isMainFrame else { return }
        // Only the widget's own page may talk to the app.
        let origin = message.frameInfo.securityOrigin
        guard isWidgetOrigin(protocol: origin.protocol, host: origin.host, port: origin.port, configuration: core.configuration) else { return }
        guard let parsed = PageMessage.parse(message.body) else { return }
        switch parsed {
        case .loaded:
            post(core.initMessage(for: self))
        case .ready:
            watchdog.cancel()
            spinner.stopAnimating()
            hideProblem()
            core.pageReady(self)
            MedGANSupport.onEvent?(.ready)
        case let .unavailable(code):
            watchdog.cancel()
            spinner.stopAnimating()
            showProblem(Strings.text(.unavailable, core.language), retry: true)
            MedGANSupport.onEvent?(.unavailable(code: code))
        case .close:
            MedGANSupport.onEvent?(.close)
            onClose?()
        case let .event(event):
            MedGANSupport.onEvent?(event)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let core else { return .cancel }
        let decision = NavigationDecision.decide(
            navigationAction.request.url,
            configuration: core.configuration,
            userInitiated: navigationAction.navigationType == .linkActivated || navigationAction.targetFrame == nil,
            mainFrame: navigationAction.targetFrame?.isMainFrame ?? false
        )
        switch decision {
        case .allow:
            return .allow
        case .openExternally:
            if let url = navigationAction.request.url { UIApplication.shared.open(url, options: [:], completionHandler: nil) }
            return .cancel
        case .cancel:
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    private func failed(_ error: Error) {
        // A cancelled navigation (a refused link) is not a failure of the chat.
        if (error as NSError).domain == NSURLErrorDomain, (error as NSError).code == NSURLErrorCancelled { return }
        if (error as NSError).domain == "WebKitErrorDomain", (error as NSError).code == 102 { return }
        fail(code: "network")
    }

    /// The chat cannot be shown: the retry message, and `unavailable` to the app.
    private func fail(code: String) {
        guard let core else { return }
        watchdog.cancel()
        spinner.stopAnimating()
        core.pageGone(self)
        showProblem(Strings.text(.unavailable, core.language), retry: true)
        MedGANSupport.onEvent?(.unavailable(code: code))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // The page is gone; load it again. It posts `loaded` and gets a fresh `init`. After a few
        // automatic reloads the retry message takes over, so a page that always kills the
        // process cannot loop.
        guard let core else { return }
        core.pageGone(self)
        if reloads.consume() {
            load(core)
        } else {
            fail(code: "crash")
        }
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // No pop-up windows. A link meant for a new window opens in the system browser.
        if let core, NavigationDecision.decide(navigationAction.request.url, configuration: core.configuration, userInitiated: true, mainFrame: false) == .openExternally,
           let url = navigationAction.request.url {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        return nil
    }

    // MARK: - The native message

    private func buildProblemView() {
        problem.axis = .vertical
        problem.spacing = 16
        problem.alignment = .center
        problem.isHidden = true
        problem.translatesAutoresizingMaskIntoConstraints = false
        problemLabel.numberOfLines = 0
        problemLabel.textAlignment = .center
        problemLabel.font = .preferredFont(forTextStyle: .body)
        problemLabel.adjustsFontForContentSizeCategory = true
        problemLabel.accessibilityIdentifier = "support.unavailable"
        retryButton.accessibilityIdentifier = "support.retry"
        retryButton.addTarget(self, action: #selector(retry), for: .touchUpInside)
        closeButton.accessibilityIdentifier = "support.close"
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        problem.addArrangedSubview(problemLabel)
        problem.addArrangedSubview(retryButton)
        problem.addArrangedSubview(closeButton)
        addSubview(problem)
        NSLayoutConstraint.activate([
            problem.centerYAnchor.constraint(equalTo: centerYAnchor),
            problem.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor, constant: 16),
            problem.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor, constant: -16),
        ])
    }

    private func showProblem(_ text: String, retry: Bool) {
        let language = core?.language ?? .detect()
        problemLabel.text = text
        retryButton.setTitle(Strings.text(.retry, language), for: .normal)
        retryButton.isHidden = !retry
        closeButton.setTitle(Strings.text(.close, language), for: .normal)
        closeButton.isHidden = onClose == nil
        semanticContentAttribute = language == .ar ? .forceRightToLeft : .forceLeftToRight
        webView?.isHidden = true
        problem.isHidden = false
    }

    private func hideProblem() {
        problem.isHidden = true
        webView?.isHidden = false
    }

    @objc private func retry() {
        guard let core else { return }
        reloads.reset()
        load(core)
    }

    @objc private func close() {
        onClose?()
    }
}

/// The few native strings: everything else is the page's.
enum Strings {
    enum Key { case unavailable, retry, close, notConfigured }

    static func text(_ key: Key, _ language: SupportLanguage) -> String {
        switch (key, language) {
        case (.unavailable, .en): return "Chat is not available right now."
        case (.unavailable, .ar): return "المحادثة غير متاحة الآن."
        case (.retry, .en): return "Try again"
        case (.retry, .ar): return "حاول مرة أخرى"
        case (.close, .en): return "Close"
        case (.close, .ar): return "إغلاق"
        case (.notConfigured, .en): return "Chat is not set up in this app."
        case (.notConfigured, .ar): return "المحادثة غير مُعدة في هذا التطبيق."
        }
    }
}
#endif
