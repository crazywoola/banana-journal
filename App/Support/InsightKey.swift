import Foundation
import Security
import JournalCore

/// No key value is exposed to the views after saving. Authentication and the
/// journal payload follow separate paths and only meet at the HTTP request.
enum InsightKey {
    enum Problem: LocalizedError {
        case empty, invalid, locked
        var errorDescription: String? {
            switch self {
            case .empty: "请先在本机设置 OpenAI API Key。"
            case .invalid: "请填写完整的 OpenAI API Key，检查是否包含空格。"
            case .locked: "无法访问系统钥匙串，请解锁设备后重试。"
            }
        }
    }

    private static var query: [String: Any] {
        var item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "BananaJournal") + ".OpenAI",
            kSecAttrAccount as String: "insights-v1"
        ]
        #if os(iOS)
        item[kSecAttrSynchronizable as String] = false
        #elseif os(macOS)
        // Locally built ad-hoc apps have no App ID entitlement for the data
        // protection keychain. Use the local login keychain, never iCloud.
        item[kSecUseDataProtectionKeychain as String] = false
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if let run = ProcessInfo.processInfo.environment["JOURNAL_TEST_RUN"].flatMap(UUID.init) {
            item[kSecAttrAccount as String] = run.uuidString
        }
        #endif
        return item
    }

    static func isConfigured() throws -> Bool {
        // Only check for existence. Do not fetch or display the secret.
        switch SecItemCopyMatching(query as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw Problem.locked
        }
    }

    static func save(_ raw: String) throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-"), (20...512).contains(key.utf8.count),
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Problem.invalid }
        var value: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        #if os(iOS)
        value[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = query.merging(value) { _, new in new }
            item[kSecAttrLabel as String] = "蕉记 · OpenAI"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Problem.locked }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Problem.locked }
    }

    static func generate(_ entries: [JournalEntry], prompt: InsightPrompt) async throws -> String {
        var item = query
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { throw Problem.empty }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8)
        else { throw Problem.locked }
        try Task.checkCancellation()
        return try await JournalInsights.generate(entries, prompt: prompt, apiKey: key)
    }
}
