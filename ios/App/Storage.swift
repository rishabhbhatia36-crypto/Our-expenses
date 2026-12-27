import Foundation
import Security

/// Keeps the login in the phone's keychain. It stays on this phone and is not copied to backups on other devices.
struct KeychainSession: SessionStore {
    private struct Failure: Error { var code: OSStatus }
    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ourexpenses.session", kSecAttrAccount as String: "main"]
    }

    func load() throws -> Session? {
        var q = item, out: CFTypeRef?
        q[kSecReturnData as String] = true
        let code = SecItemCopyMatching(q as CFDictionary, &out)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let d = out as? Data else { throw Failure(code: code) }
        return try? JSONDecoder().decode(Session.self, from: d)
    }

    func save(_ s: Session?) throws {
        guard let s else { SecItemDelete(item as CFDictionary); return }
        let new: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(s),
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var code = SecItemUpdate(item as CFDictionary, new as CFDictionary)
        if code == errSecItemNotFound { code = SecItemAdd(item.merging(new) { $1 } as CFDictionary, nil) }
        guard code == errSecSuccess else { throw Failure(code: code) }
    }
}

/// The phone's own copy of the expenses.
struct DiskState: StateStore {
    private var url: URL { URL.applicationSupportDirectory.appendingPathComponent("state.json") }

    func load() -> SavedState? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedState.self, from: d)
    }

    func save(_ s: SavedState?) {
        guard let s else { try? FileManager.default.removeItem(at: url); return }
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(s) else { return }
        try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
