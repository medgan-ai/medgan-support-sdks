@testable import MedGANSupport
import Foundation

let testAnonymous = String(repeating: "c", count: 32)
let testKey = "mk_test1234567890"

func testConfiguration(_ base: String = "https://widget.example.test") throws -> SupportConfiguration {
    try SupportConfiguration.validated(widgetBase: base, appKey: testKey)
}

/// Decodes the JSON argument of a `window.MedGANApp.receive(...)` script.
func payload(of script: String) throws -> [String: Any] {
    let prefix = "window.MedGANApp&&window.MedGANApp.receive("
    guard script.hasPrefix(prefix), script.hasSuffix(");") else { throw CocoaError(.coderReadCorrupt) }
    let json = script.dropFirst(prefix.count).dropLast(2)
    let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
    guard let dictionary = object as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
    return dictionary
}

/// A store whose every call fails, like a Keychain that is unavailable.
final class FailingStore: SecureStore {
    struct Failure: Error {}
    func read(_ name: String) throws -> String? { throw Failure() }
    func write(_ name: String, _ value: String?) throws { throw Failure() }
}

/// A page that records what the core sends it.
@MainActor
final class FakePage: SupportPage {
    var state = PageState()
    var sent: [HostMessage] = []
    func post(_ message: HostMessage) { sent.append(message) }
}
