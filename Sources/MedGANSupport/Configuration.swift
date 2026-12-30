import Foundation

/// The interface language of the chat.
public enum SupportLanguage: String, CaseIterable, Sendable {
    case en
    case ar

    /// Arabic when the device's first preferred language is Arabic, otherwise English.
    static func detect(preferred: [String] = Locale.preferredLanguages) -> SupportLanguage {
        (preferred.first ?? "").lowercased().hasPrefix("ar") ? .ar : .en
    }
}

/// Why `MedGANSupport.configure` refused its values.
public enum SupportConfigurationError: Error, Equatable, LocalizedError {
    /// The widget base is not an https URL.
    case invalidWidgetBase
    /// The key is not an app key (`mk_...`).
    case invalidAppKey

    public var errorDescription: String? {
        switch self {
        case .invalidWidgetBase: return "widgetBase must be an https URL, for example https://widget.example.com"
        case .invalidAppKey: return "appKey must be an app key that starts with mk_"
        }
    }
}

struct SupportConfiguration: Equatable, Sendable {
    /// The widget base without a trailing slash.
    let widgetBase: String
    let appKey: String
    /// The only host the chat's WebView may load, lowercased.
    let host: String
    /// The explicit port, or nil for the https default (443 is the same as no port).
    let port: Int?

    /// Whether a customer token signed in under `other` may be carried to this configuration:
    /// only when the workspace key is unchanged. A token minted for one workspace must not be
    /// sent to another workspace's page, so a changed key needs a new `identify`.
    func carriesTokenFrom(_ other: SupportConfiguration) -> Bool { appKey == other.appKey }

    /// The chat page (docs/install/mobile-bridge.md in mg-support-backend).
    let pageURL: URL

    static func validated(widgetBase: String, appKey: String) throws -> SupportConfiguration {
        var base = widgetBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              let page = URL(string: base + "/v1/app.html")
        else { throw SupportConfigurationError.invalidWidgetBase }

        let key = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // The page's own rule: mk_ and 8 to 61 more characters.
        guard key.range(of: "^mk_[A-Za-z0-9_-]{8,61}$", options: .regularExpression) != nil
        else { throw SupportConfigurationError.invalidAppKey }
        return SupportConfiguration(widgetBase: base, appKey: key, host: host, port: Self.normalizedPort(url.port), pageURL: page)
    }

    /// WebKit reports a URL without its default port, so `:443` is dropped on both sides of every comparison.
    static func normalizedPort(_ port: Int?) -> Int? {
        guard let port, port != 443, port > 0 else { return nil }
        return port
    }

    /// Keeps two workspaces in one app apart in storage. The key itself is public.
    var slot: String { String(appKey.dropFirst(3).prefix(12)) }
}
