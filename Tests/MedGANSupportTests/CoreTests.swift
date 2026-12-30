@testable import MedGANSupport
import XCTest

@MainActor
final class CoreTests: XCTestCase {
    private func makeCore(language: SupportLanguage? = .en) throws -> SupportCore {
        SupportCore(configuration: try testConfiguration(), store: MemoryStore(), language: language, random: { testAnonymous })
    }

    func testInitThenOpenAfterReady() throws {
        let core = try makeCore()
        let page = FakePage()
        XCTAssertEqual(core.initMessage(for: page), .initialize(key: testKey, version: MedGANSupport.version, lang: .en, anonymousId: testAnonymous, token: nil))
        core.pageReady(page)
        XCTAssertEqual(page.sent, [.open])
        core.pageReady(page) // the page says ready again after a language change
        XCTAssertEqual(page.sent, [.open])
    }

    func testTokenKnownBeforeTheFirstPageGoesInInit() throws {
        let core = try makeCore()
        core.identify(" jwt.token ")
        let page = FakePage()
        XCTAssertEqual(core.initMessage(for: page), .initialize(key: testKey, version: MedGANSupport.version, lang: .en, anonymousId: testAnonymous, token: "jwt.token"))
        core.pageReady(page)
        XCTAssertEqual(page.sent, [.open], "no second identify")
    }

    func testMessagesWaitForReadyAndGoInOrder() throws {
        let core = try makeCore()
        let page = FakePage()
        _ = core.initMessage(for: page)
        core.send("first")
        core.identify("jwt.token")
        core.setLanguage(.ar)
        XCTAssertTrue(page.sent.isEmpty, "nothing before ready")
        core.pageReady(page)
        XCTAssertEqual(page.sent, [.open, .identify(token: "jwt.token"), .language(.ar), .send(text: "first")])
        core.send("  ")
        core.send(String(repeating: "x", count: 4001))
        XCTAssertEqual(page.sent.count, 4, "blank and too long are dropped")
    }

    func testSignInBetweenPagesIsAHandOver() throws {
        let core = try makeCore()
        let first = FakePage()
        _ = core.initMessage(for: first)
        core.pageReady(first)
        core.pageGone(first)
        core.identify("jwt.token") // no page showing
        let second = FakePage()
        guard case let .initialize(_, _, _, _, token) = core.initMessage(for: second) else { return XCTFail("not init") }
        XCTAssertNil(token, "the new page starts where the last one was")
        core.pageReady(second)
        XCTAssertEqual(second.sent, [.open, .identify(token: "jwt.token")])
    }

    func testLogoutWithoutAPageIsReplayed() throws {
        let core = try makeCore()
        core.logout()
        let page = FakePage()
        _ = core.initMessage(for: page)
        core.pageReady(page)
        XCTAssertEqual(page.sent, [.open, .logout], "the stored conversation may be the customer's")
        core.pageReady(page)
        XCTAssertEqual(page.sent, [.open, .logout])
    }

    func testLogoutAndSignInWhileShowing() throws {
        let core = try makeCore()
        let page = FakePage()
        _ = core.initMessage(for: page)
        core.pageReady(page)
        core.identify("a")
        core.identify("a")
        core.logout()
        core.identify("b")
        XCTAssertEqual(page.sent, [.open, .identify(token: "a"), .logout, .identify(token: "b")])
    }

    func testLanguageNilFollowsTheDevice() throws {
        let core = try makeCore(language: .ar)
        let page = FakePage()
        _ = core.initMessage(for: page)
        core.pageReady(page)
        core.setLanguage(nil)
        XCTAssertEqual(core.language, SupportLanguage.detect())
        let expected: [HostMessage] = SupportLanguage.detect() == .ar ? [.open] : [.open, .language(.en)]
        XCTAssertEqual(page.sent, expected)
    }

    func testOnlyTheLatestPageGetsMessages() throws {
        let core = try makeCore()
        let old = FakePage()
        _ = core.initMessage(for: old)
        core.pageReady(old)
        let fresh = FakePage()
        _ = core.initMessage(for: fresh)
        core.pageReady(fresh)
        core.send("hi")
        XCTAssertEqual(old.sent, [.open])
        XCTAssertEqual(fresh.sent, [.open, .send(text: "hi")])
    }

    func testAPageAfterLogoutStartsAnonymous() throws {
        let core = try makeCore()
        core.identify("jwt.token")
        let first = FakePage()
        guard case let .initialize(_, _, _, _, firstToken) = core.initMessage(for: first) else { return XCTFail("not init") }
        XCTAssertEqual(firstToken, "jwt.token")
        core.pageReady(first)
        core.pageGone(first)
        core.logout() // no page showing
        let second = FakePage()
        guard case let .initialize(_, _, _, _, token) = core.initMessage(for: second) else { return XCTFail("not init") }
        XCTAssertNil(token, "the signed-out token never reaches a new page")
        core.pageReady(second)
        XCTAssertEqual(second.sent, [.open, .logout], "and its stored conversation is reset")
    }

    func testLogoutWhileShowingThenANewPageStartsAnonymous() throws {
        let core = try makeCore()
        core.identify("jwt.token")
        let first = FakePage()
        _ = core.initMessage(for: first)
        core.pageReady(first)
        core.logout()
        XCTAssertEqual(first.sent, [.open, .logout])
        core.pageGone(first)
        let second = FakePage()
        guard case let .initialize(_, _, _, _, token) = core.initMessage(for: second) else { return XCTFail("not init") }
        XCTAssertNil(token)
        core.pageReady(second)
        XCTAssertEqual(second.sent, [.open])
    }

    func testLogoutDropsTextsWaitingForAPage() throws {
        let core = try makeCore()
        core.identify("jwt.a")
        core.send("Ask about order 4471") // no page showing yet
        XCTAssertEqual(core.queuedSends, ["Ask about order 4471"])
        core.logout()
        XCTAssertEqual(core.queuedSends, [], "the signed-out customer's text must not reach the next customer")
        let page = FakePage()
        _ = core.initMessage(for: page)
        core.pageReady(page)
        XCTAssertEqual(page.sent, [.open, .logout], "no send after the logout")
        core.send("after")
        XCTAssertEqual(page.sent.last, .send(text: "after"), "texts sent after the logout still go")
    }

    func testWaitingTextsAreCappedOldestFirst() throws {
        let core = try makeCore()
        for index in 1...8 { core.send("q\(index)") }
        XCTAssertEqual(core.queuedSends, ["q4", "q5", "q6", "q7", "q8"])
        let page = FakePage()
        _ = core.initMessage(for: page)
        core.pageReady(page)
        XCTAssertEqual(page.sent, [.open] + (4...8).map { .send(text: "q\($0)") })
    }
}
