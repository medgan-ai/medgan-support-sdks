@testable import MedGANSupport
import XCTest

final class StorageTests: XCTestCase {
    func testAnonymousIdIsCreatedOnceAndKept() {
        var calls = 0
        let backing = MemoryStore()
        let identity = IdentityStore(store: backing, slot: "slot") {
            calls += 1
            return testAnonymous
        }
        XCTAssertEqual(identity.anonymousId, testAnonymous)
        XCTAssertEqual(identity.anonymousId, testAnonymous)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(try backing.read("mgs.slot.anon"), testAnonymous)
        let relaunched = IdentityStore(store: backing, slot: "slot") { "unused" }
        XCTAssertEqual(relaunched.anonymousId, testAnonymous)
    }

    func testInvalidSavedIdIsReplaced() throws {
        let backing = MemoryStore()
        try backing.write("mgs.slot.anon", "SHORT")
        let identity = IdentityStore(store: backing, slot: "slot") { testAnonymous }
        XCTAssertEqual(identity.anonymousId, testAnonymous)
        XCTAssertEqual(try backing.read("mgs.slot.anon"), testAnonymous)
    }

    func testFailingStoreKeepsTheIdForThisLaunch() {
        var calls = 0
        let identity = IdentityStore(store: FailingStore(), slot: "slot") {
            calls += 1
            return testAnonymous
        }
        XCTAssertEqual(identity.anonymousId, testAnonymous)
        XCTAssertEqual(identity.anonymousId, testAnonymous)
        XCTAssertEqual(calls, 1)
    }

    func testWorkspacesAreKeptApart() {
        let backing = MemoryStore()
        let a = IdentityStore(store: backing, slot: "a") { String(repeating: "a", count: 32) }
        let b = IdentityStore(store: backing, slot: "b") { String(repeating: "b", count: 32) }
        XCTAssertNotEqual(a.anonymousId, b.anonymousId)
    }

    func testRandomIdsAre32LowercaseHex() {
        let id = IdentityStore.randomHex()
        XCTAssertNotNil(id.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
        XCTAssertTrue(IdentityStore.isAnonymousId(id))
        XCTAssertNotEqual(id, IdentityStore.randomHex())
    }

    func testKeychainRoundTrip() throws {
        let store = KeychainStore(service: "ai.medgan.support.tests")
        do {
            try store.write("probe", "value")
        } catch {
            throw XCTSkip("the Keychain is not available here: \(error)")
        }
        XCTAssertEqual(try store.read("probe"), "value")
        try store.write("probe", nil)
        XCTAssertNil(try store.read("probe"))
    }
}
