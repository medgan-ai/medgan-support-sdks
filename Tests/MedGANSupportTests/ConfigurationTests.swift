@testable import MedGANSupport
import XCTest

final class ConfigurationTests: XCTestCase {
    func testAcceptsHttpsAndAppKeys() throws {
        let config = try SupportConfiguration.validated(widgetBase: " https://Widget.Example.test/ ", appKey: " mk_test1234567890 ")
        XCTAssertEqual(config.widgetBase, "https://Widget.Example.test")
        XCTAssertEqual(config.host, "widget.example.test")
        XCTAssertEqual(config.appKey, testKey)
        XCTAssertEqual(config.pageURL.absoluteString, "https://Widget.Example.test/v1/app.html")
        XCTAssertEqual(try testConfiguration("https://cdn.example.test/support").pageURL.absoluteString, "https://cdn.example.test/support/v1/app.html")
    }

    func testRefusesOtherWidgetBases() {
        for base in ["http://widget.example.test", "widget.example.test", "", "https://", "https://user:pw@widget.example.test",
                     "https://widget.example.test?x=1", "https://widget.example.test#x", "file:///tmp", "javascript:alert(1)"] {
            XCTAssertThrowsError(try SupportConfiguration.validated(widgetBase: base, appKey: testKey), base) { error in
                XCTAssertEqual(error as? SupportConfigurationError, .invalidWidgetBase)
            }
        }
    }

    func testRefusesOtherKeys() {
        for key in ["wk_test1234567890", "mk_short", "mk_", "", "mk_has space12345", "mk_" + String(repeating: "a", count: 62), "mk_\"quote123456"] {
            XCTAssertThrowsError(try SupportConfiguration.validated(widgetBase: "https://widget.example.test", appKey: key), key) { error in
                XCTAssertEqual(error as? SupportConfigurationError, .invalidAppKey)
            }
        }
    }

    @MainActor
    func testConfigureKeepsTheCoreForTheSameValues() throws {
        try MedGANSupport.configure(widgetBase: "https://widget.example.test", appKey: testKey)
        let first = SupportCore.shared
        try MedGANSupport.configure(widgetBase: "https://widget.example.test/", appKey: testKey, language: .ar)
        XCTAssertTrue(SupportCore.shared === first)
        XCTAssertEqual(SupportCore.shared?.language, .ar)
        XCTAssertThrowsError(try MedGANSupport.configure(widgetBase: "http://widget.example.test", appKey: testKey))
        XCTAssertTrue(SupportCore.shared === first, "a refused configure keeps the working one")
        XCTAssertTrue(MedGANSupport.isConfigured)
    }

    @MainActor
    func testTokenIsCarriedOnlyWhenTheKeyIsUnchanged() throws {
        let other = "mk_other1234567890"
        try MedGANSupport.configure(widgetBase: "https://widget.example.test", appKey: testKey)
        MedGANSupport.identify(token: "jwt.token")
        try MedGANSupport.configure(widgetBase: "https://widget2.example.test", appKey: testKey)
        XCTAssertEqual(SupportCore.shared?.token, "jwt.token", "same key keeps the customer")
        try MedGANSupport.configure(widgetBase: "https://widget2.example.test", appKey: other)
        XCTAssertNil(SupportCore.shared?.token, "a different workspace key needs a new identify")
        MedGANSupport.identify(token: "jwt.other")
        XCTAssertEqual(SupportCore.shared?.token, "jwt.other")
        MedGANSupport.logout()
    }

    func testLanguageDetection() {
        XCTAssertEqual(SupportLanguage.detect(preferred: ["ar-EG"]), .ar)
        XCTAssertEqual(SupportLanguage.detect(preferred: ["en-US", "ar"]), .en)
        XCTAssertEqual(SupportLanguage.detect(preferred: []), .en)
    }

    func testExplicitDefaultPortIsTheSameOrigin() throws {
        let explicit = try testConfiguration("https://widget.example.test:443")
        XCTAssertNil(explicit.port)
        for url in ["https://widget.example.test/v1/app.html", "https://widget.example.test:443/v1/app.html"] {
            XCTAssertEqual(NavigationDecision.decide(URL(string: url), configuration: explicit, userInitiated: false, mainFrame: true), .allow, url)
        }
        let custom = try testConfiguration("https://widget.example.test:8443")
        XCTAssertEqual(custom.port, 8443)
        XCTAssertEqual(NavigationDecision.decide(URL(string: "https://widget.example.test:8443/x"), configuration: custom, userInitiated: false, mainFrame: true), .allow)
        XCTAssertEqual(NavigationDecision.decide(URL(string: "https://widget.example.test/x"), configuration: custom, userInitiated: false, mainFrame: true), .cancel)
    }
}
