import Foundation

/// What the chat page tells the app. Set `MedGANSupport.onEvent` to receive them.
public enum SupportEvent: Equatable, Sendable {
    /// The chat is showing (sent again after a language change).
    case ready
    /// The key was refused or the network failed; the SDK shows a native error.
    case unavailable(code: String)
    /// The user pressed the chat's close button.
    case close
    /// The assistant finished a reply.
    case message
    /// The conversation was passed to a person.
    case escalated
    /// An anonymous conversation was handed to the signed-in customer.
    case identified
}

/// A message from the app to the page (docs/install/mobile-bridge.md in mg-support-backend).
enum HostMessage: Equatable {
    case initialize(key: String, version: String, lang: SupportLanguage, anonymousId: String, token: String?)
    case open
    case identify(token: String)
    case logout
    case language(SupportLanguage)
    case send(text: String)

    var payload: [String: Any] {
        switch self {
        case let .initialize(key, version, lang, anonymousId, token):
            var payload: [String: Any] = [
                "v": 1, "type": "init", "key": key, "platform": "ios", "version": version,
                "lang": lang.rawValue, "anonymousId": anonymousId,
            ]
            if let token { payload["token"] = token }
            return payload
        case .open: return ["v": 1, "type": "open"]
        case let .identify(token): return ["v": 1, "type": "identify", "token": token]
        case .logout: return ["v": 1, "type": "logout"]
        case let .language(lang): return ["v": 1, "type": "language", "lang": lang.rawValue]
        case let .send(text): return ["v": 1, "type": "send", "text": text]
        }
    }

    /// The JavaScript that hands this message to the page. The payload is JSON-encoded, never
    /// pasted into the script as text, so quotes, newlines and `</script>` stay data.
    var script: String {
        // JSONSerialization cannot fail for these plain string and number dictionaries.
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        let json = String(decoding: data, as: UTF8.self)
            // Line and paragraph separators are valid in JSON but end a line in older JavaScript.
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return "window.MedGANApp&&window.MedGANApp.receive(\(json));"
    }
}

/// A message from the page to the app.
enum PageMessage: Equatable {
    case loaded
    case ready
    case unavailable(code: String)
    case close
    case event(SupportEvent)

    /// Longest JSON text accepted from the page, in UTF-16 units (as on Android).
    static let maxBodyLength = 65_536

    /// The page posts objects (a dictionary in WebKit); a JSON string is accepted too.
    static func parse(_ body: Any) -> PageMessage? {
        var object = body
        if let text = body as? String {
            // The same cap as the Android bridge; a larger body is not parsed.
            guard text.utf16.count <= maxBodyLength else { return nil }
            guard let data = text.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) else { return nil }
            object = parsed
        }
        guard let message = object as? [String: Any],
              (message["v"] as? NSNumber)?.intValue == 1,
              let type = message["type"] as? String
        else { return nil }
        switch type {
        case "loaded": return .loaded
        case "ready": return .ready
        case "close": return .close
        case "unavailable":
            let code = (message["code"] as? String) ?? ""
            return .unavailable(code: String(code.prefix(40)))
        case "event":
            switch message["name"] as? String {
            case "message": return .event(.message)
            case "escalated": return .event(.escalated)
            case "identified": return .event(.identified)
            default: return nil
            }
        default: return nil
        }
    }
}

/// Whether a script message comes from the widget's own origin: https, the same host and the same
/// port. WebKit reports port 0 for the default port.
func isWidgetOrigin(protocol scheme: String, host: String, port: Int, configuration: SupportConfiguration) -> Bool {
    scheme.lowercased() == "https"
        && host.lowercased() == configuration.host
        && SupportConfiguration.normalizedPort(port) == configuration.port
}

/// What the chat's WebView does with a navigation.
enum NavigationDecision: Equatable {
    /// The widget's own page over https.
    case allow
    /// Another http(s) link the user tapped: cancel it and open it in the system browser.
    case openExternally
    case cancel

    static func decide(_ url: URL?, configuration: SupportConfiguration, userInitiated: Bool, mainFrame: Bool) -> NavigationDecision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if mainFrame, scheme == "https", url.host?.lowercased() == configuration.host, SupportConfiguration.normalizedPort(url.port) == configuration.port {
            return .allow
        }
        if userInitiated, scheme == "https" || scheme == "http", url.host != nil {
            return .openExternally
        }
        return .cancel
    }
}
