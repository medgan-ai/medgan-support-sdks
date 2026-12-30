import Foundation

/// The MedGAN Support SDK: the website widget's chat in a WebView, with a small native API.
/// Configure it once (usually at launch), then present `SupportChatView` (SwiftUI) or
/// `SupportChatViewController` (UIKit).
///
/// ```swift
/// try MedGANSupport.configure(widgetBase: widgetBase, appKey: appKey)
/// MedGANSupport.identify(token: customerToken) // when a customer signs in
/// MedGANSupport.logout()                       // when they sign out
/// ```
public enum MedGANSupport {
    /// The SDK version, sent by the page as `X-Client: ios/<version>`. The one place it is set.
    public static let version = "1.0.0"

    /// Receives the chat's events (ready, unavailable, close, message, escalated, identified)
    /// on the main thread.
    @MainActor public static var onEvent: ((SupportEvent) -> Void)?

    @MainActor private static var pendingToken: String?

    /// Points the SDK at a workspace. `widgetBase` is the widget domain from the Install page
    /// (https only, for example `https://widget.support.medgan.ai`) and `appKey` an app key
    /// (`mk_...`). `language` forces the interface language; nil follows the device. Calling it
    /// again with the same values keeps the conversation. Switching to a different `appKey` drops the
    /// customer token: call `identify` again for the new workspace.
    @MainActor
    public static func configure(widgetBase: String, appKey: String, language: SupportLanguage? = nil) throws {
        let configuration = try SupportConfiguration.validated(widgetBase: widgetBase, appKey: appKey)
        if let current = SupportCore.shared, current.configuration == configuration {
            current.setLanguage(language)
            return
        }
        let core = SupportCore(configuration: configuration, store: KeychainStore(), language: language)
        // A token signed in under another workspace key is not carried over: the app must
        // call `identify` again for the new workspace. A token passed before `configure` stays.
        let carried = SupportCore.shared.flatMap { configuration.carriesTokenFrom($0.configuration) ? $0.token : nil }
        if let token = pendingToken ?? carried {
            core.identify(token)
        }
        pendingToken = nil
        SupportCore.shared = core
    }

    /// Whether `configure` has succeeded.
    @MainActor public static var isConfigured: Bool { SupportCore.shared != nil }

    /// Signs the customer in with a token from your backend (a short-lived JWT). If an
    /// anonymous conversation is in progress it is handed to the customer and continues. The
    /// token is kept in memory only.
    @MainActor
    public static func identify(token: String) {
        guard let core = SupportCore.shared else {
            pendingToken = token
            return
        }
        core.identify(token)
    }

    /// Forgets the customer token; the chat starts a new anonymous conversation.
    @MainActor
    public static func logout() {
        pendingToken = nil
        SupportCore.shared?.logout()
    }

    /// Changes the interface language (nil follows the device).
    @MainActor
    public static func setLanguage(_ language: SupportLanguage?) {
        SupportCore.shared?.setLanguage(language)
    }

    /// Asks a question on the user's behalf (for example from an "Ask about this order"
    /// button). It is sent when the chat is showing; up to 4000 characters.
    @MainActor
    public static func send(_ text: String) {
        SupportCore.shared?.send(text)
    }
}
