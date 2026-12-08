import Foundation
import Security

/// Stores the trial start date in the Keychain. Unlike UserDefaults, Keychain items
/// survive app deletion, so uninstalling and reinstalling does not restart the trial.
enum TrialKeychain {
    private static let service = "EvDisplay.trial"
    private static let account = "firstLaunchDate"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    /// Returns the stored trial start date, or nil if none has been saved yet.
    static func readStartDate() -> Date? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let text = String(data: data, encoding: .utf8),
              let seconds = TimeInterval(text) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    #if DEBUG
    /// Test-only: clears the saved start date so the trial can be restarted.
    static func deleteStartDate() {
        SecItemDelete(baseQuery as CFDictionary)
    }
    #endif

    @discardableResult
    static func saveStartDate(_ date: Date) -> Bool {
        var attributes = baseQuery
        attributes[kSecValueData as String] = Data(String(date.timeIntervalSince1970).utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
}
