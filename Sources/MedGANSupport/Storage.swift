import Foundation
import Security

/// Where the SDK keeps the anonymous visitor id. Never the customer token.
protocol SecureStore: AnyObject {
    func read(_ name: String) throws -> String?
    func write(_ name: String, _ value: String?) throws
}

struct KeychainError: Error, Equatable {
    var status: OSStatus
}

/// The Keychain: generic passwords readable after the first unlock, never synced or restored
/// to another device.
final class KeychainStore: SecureStore {
    private let service: String

    init(service: String = "ai.medgan.support") {
        self.service = service
    }

    private func query(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name,
        ]
    }

    func read(_ name: String) throws -> String? {
        var query = query(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    func write(_ name: String, _ value: String?) throws {
        let query = query(name)
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}

/// Values in memory only.
final class MemoryStore: SecureStore {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    func read(_ name: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[name]
    }

    func write(_ name: String, _ value: String?) throws {
        lock.lock(); defer { lock.unlock() }
        values[name] = value
    }
}

/// The anonymous visitor id for one workspace key: 32 lowercase hex characters, generated once
/// and kept in the secure store. If the store fails (for example a Keychain error) the id is
/// kept in memory for this launch, so chat still works; it is just not remembered.
final class IdentityStore {
    private let store: SecureStore
    private let slot: String
    private let random: () -> String
    private var memory: String?
    private let lock = NSLock()

    init(store: SecureStore, slot: String, random: @escaping () -> String = IdentityStore.randomHex) {
        self.store = store
        self.slot = slot
        self.random = random
    }

    private var name: String { "mgs.\(slot).anon" }

    static func isAnonymousId(_ value: String) -> Bool {
        value.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil
    }

    /// The saved anonymous id, or a new random one (saved) when there is none or it is invalid.
    var anonymousId: String {
        lock.lock(); defer { lock.unlock() }
        if let memory { return memory }
        if let saved = (try? store.read(name)) ?? nil, Self.isAnonymousId(saved) { return saved }
        let fresh = random()
        do {
            try store.write(name, fresh)
        } catch {
            memory = fresh
        }
        return fresh
    }

    /// 32 random lowercase hex characters.
    static func randomHex() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            bytes = (0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
