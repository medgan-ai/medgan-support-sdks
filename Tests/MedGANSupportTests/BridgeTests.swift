@testable import MedGANSupport
import XCTest

final class BridgeTests: XCTestCase {
    func testInitPayload() throws {
        let message = HostMessage.initialize(key: testKey, version: "1.0.0", lang: .ar, anonymousId: testAnonymous, token: "jwt.token")
        let body = try payload(of: message.script)
        XCTAssertEqual(body["v"] as? Int, 1)
        XCTAssertEqual(body["type"] as? String, "init")
        XCTAssertEqual(body["key"] as? String, testKey)
        XCTAssertEqual(body["platform"] as? String, "ios")
        XCTAssertEqual(body["version"] as? String, "1.0.0")
        XCTAssertEqual(body["lang"] as? String, "ar")
        XCTAssertEqual(body["anonymousId"] as? String, testAnonymous)
        XCTAssertEqual(body["token"] as? String, "jwt.token")

        let anonymous = try payload(of: HostMessage.initialize(key: testKey, version: "1.0.0", lang: .en, anonymousId: testAnonymous, token: nil).script)
        XCTAssertNil(anonymous["token"], "no token key for an anonymous visitor")
    }

    func testIdentifyLogoutLanguageOpenPayloads() throws {
        let identify = try payload(of: HostMessage.identify(token: "a\"b").script)
        XCTAssertEqual(identify["type"] as? String, "identify")
        XCTAssertEqual(identify["token"] as? String, "a\"b")
        XCTAssertEqual(try payload(of: HostMessage.logout.script)["type"] as? String, "logout")
        XCTAssertEqual(try payload(of: HostMessage.open.script)["type"] as? String, "open")
        let language = try payload(of: HostMessage.language(.ar).script)
        XCTAssertEqual(language["type"] as? String, "language")
        XCTAssertEqual(language["lang"] as? String, "ar")
    }

    func testSendTextStaysData() throws {
        let tricky = [
            "He said \"refund\" and 'now'",
            "line one\nline two\r\n\ttab",
            "كم تستغرق المبالغ المستردة؟",
            "</script><script>alert(1)</script>",
            "back\\slash \u{2028} sep \u{2029} end",
            "\"); alert(1); (\"",
        ]
        for text in tricky {
            let script = HostMessage.send(text: text).script
            XCTAssertEqual(try payload(of: script)["text"] as? String, text)
            XCTAssertFalse(script.contains("\n"), "no raw newline in the script")
            XCTAssertFalse(script.contains("\u{2028}"))
            XCTAssertFalse(script.contains("\u{2029}"))
            XCTAssertFalse(script.contains("</script>"), "the JSON encoder escapes the slash")
            // Every double quote in the script is either JSON syntax or escaped.
            let body = script.dropFirst("window.MedGANApp&&window.MedGANApp.receive(".count).dropLast(2)
            XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(body.utf8)))
        }
    }

    func testPageMessages() {
        func parse(_ body: [String: Any]) -> PageMessage? { PageMessage.parse(body) }
        XCTAssertEqual(parse(["v": 1, "type": "loaded"]), .loaded)
        XCTAssertEqual(parse(["v": 1, "type": "ready", "launcher": ["label": "Help"] as [String: Any]]), .ready)
        XCTAssertEqual(parse(["v": 1, "type": "unavailable", "code": "invalid_key"]), .unavailable(code: "invalid_key"))
        XCTAssertEqual(parse(["v": 1, "type": "close"]), .close)
        XCTAssertEqual(parse(["v": 1, "type": "event", "name": "message"]), .event(.message))
        XCTAssertEqual(parse(["v": 1, "type": "event", "name": "escalated"]), .event(.escalated))
        XCTAssertEqual(parse(["v": 1, "type": "event", "name": "identified"]), .event(.identified))
        XCTAssertEqual(PageMessage.parse(#"{"v":1,"type":"close"}"#), .close)
        XCTAssertNil(parse(["v": 2, "type": "close"]))
        XCTAssertNil(parse(["type": "close"]))
        XCTAssertNil(parse(["v": 1, "type": "event", "name": "other"]))
        XCTAssertNil(parse(["v": 1, "type": "init"]))
        XCTAssertNil(PageMessage.parse("not json"))
        XCTAssertNil(PageMessage.parse(42))
    }

    func testNavigationPolicy() throws {
        let config = try testConfiguration()
        func decide(_ url: String, user: Bool = false, main: Bool = true) -> NavigationDecision {
            NavigationDecision.decide(URL(string: url), configuration: config, userInitiated: user, mainFrame: main)
        }
        XCTAssertEqual(decide("https://widget.example.test/v1/app.html"), .allow)
        XCTAssertEqual(decide("https://WIDGET.example.test/releases/1.3.0/app.html"), .allow)
        XCTAssertEqual(decide("http://widget.example.test/v1/app.html"), .cancel, "never plain http")
        XCTAssertEqual(decide("https://widget.example.test:8443/v1/app.html"), .cancel, "another port is another origin")
        XCTAssertEqual(decide("https://widget.example.test/v1/app.html", main: false), .cancel, "no frames")
        XCTAssertEqual(decide("https://evil.example.test/"), .cancel)
        XCTAssertEqual(decide("https://widget.example.test.evil.test/"), .cancel)
        XCTAssertEqual(decide("https://example.com/refunds", user: true), .openExternally)
        XCTAssertEqual(decide("http://example.com/refunds", user: true), .openExternally)
        XCTAssertEqual(decide("file:///etc/passwd"), .cancel)
        XCTAssertEqual(decide("file:///etc/passwd", user: true), .cancel)
        XCTAssertEqual(decide("javascript:alert(1)", user: true), .cancel)
        XCTAssertEqual(decide("tel:123", user: true), .cancel)
        XCTAssertEqual(NavigationDecision.decide(nil, configuration: config, userInitiated: true, mainFrame: true), .cancel)
    }

    func testScriptMessageOriginChecksSchemeHostAndPort() throws {
        let config = try testConfiguration()
        XCTAssertTrue(isWidgetOrigin(protocol: "https", host: "widget.example.test", port: 0, configuration: config), "WebKit reports port 0 for the default")
        XCTAssertTrue(isWidgetOrigin(protocol: "https", host: "WIDGET.example.test", port: 443, configuration: config))
        XCTAssertFalse(isWidgetOrigin(protocol: "https", host: "widget.example.test", port: 8443, configuration: config), "another port is another service")
        XCTAssertFalse(isWidgetOrigin(protocol: "http", host: "widget.example.test", port: 0, configuration: config))
        XCTAssertFalse(isWidgetOrigin(protocol: "https", host: "evil.example.test", port: 0, configuration: config))
        let custom = try testConfiguration("https://widget.example.test:8443")
        XCTAssertTrue(isWidgetOrigin(protocol: "https", host: "widget.example.test", port: 8443, configuration: custom))
        XCTAssertFalse(isWidgetOrigin(protocol: "https", host: "widget.example.test", port: 0, configuration: custom))
    }

    func testStringBodiesAreCappedLikeAndroid() {
        let head = #"{"v":1,"type":"close","pad":""#
        let tail = #""}"#
        let room = PageMessage.maxBodyLength - head.utf16.count - tail.utf16.count
        XCTAssertEqual(PageMessage.parse(head + String(repeating: "a", count: room) + tail), .close, "exactly the cap is accepted")
        XCTAssertNil(PageMessage.parse(head + String(repeating: "a", count: room + 1) + tail), "one over is refused")
    }
}
