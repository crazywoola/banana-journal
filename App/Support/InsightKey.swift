import Foundation
import Security
import JournalCore

/// Credentials stay in the provider-specific keychain entry. The destination
/// shown before sending is also the only source for the key lookup and URL.
enum InsightKey {
    enum Problem: LocalizedError {
        case empty, invalid, locked
        var errorDescription: String? {
            switch self {
            case .empty: "请先设置这家供应商的 API 密钥。"
            case .invalid: "密钥格式不正确，请核对供应商、密钥和空格。"
            case .locked: "无法访问系统钥匙串，请解锁设备后重试。"
            }
        }
    }

    private static func query(_ provider: InsightProvider) -> [String: Any] {
        var item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "BananaJournal") + "." + provider.rawValue,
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

    static func isConfigured(_ provider: InsightProvider) throws -> Bool {
        // Only check for existence. Do not fetch or display the secret.
        switch SecItemCopyMatching(query(provider) as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw Problem.locked
        }
    }

    private static func validate(_ raw: String, for provider: InsightProvider) throws -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-"), (20...512).contains(key.utf8.count),
              key.utf8.allSatisfy({ (33...126).contains($0) }),
              provider != .deepSeek || !["sk-proj-", "sk-svcacct-", "sk-admin-"].contains(where: key.hasPrefix)
        else { throw Problem.invalid }
        return key
    }

    static func save(_ raw: String, for provider: InsightProvider) throws {
        let key = try validate(raw, for: provider)
        let itemQuery = query(provider)
        var value: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        #if os(iOS)
        value[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        var status = SecItemUpdate(itemQuery as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = itemQuery.merging(value) { _, new in new }
            item[kSecAttrLabel as String] = "蕉记 · " + provider.rawValue
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Problem.locked }
    }

    static func remove(_ provider: InsightProvider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Problem.locked }
    }

    static func removeAll() throws {
        var failed = false
        for provider in InsightProvider.allCases {
            do { try remove(provider) } catch { failed = true }
        }
        if failed { throw Problem.locked }
    }

    private static func read(_ provider: InsightProvider) throws -> String {
        var item = query(provider)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { throw Problem.empty }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8)
        else { throw Problem.locked }
        return try validate(key, for: provider)
    }

    static func models(for provider: InsightProvider, using entered: String) async throws -> [String] {
        try Task.checkCancellation()
        let key = try entered.isEmpty ? read(provider) : validate(entered, for: provider)
        try Task.checkCancellation()
        return try await JournalInsights.models(for: provider, apiKey: key)
    }

    static func generate(_ entries: [JournalEntry], prompt: InsightPrompt,
                         destination: InsightPreferences, focus: String? = nil) async throws -> String {
        try Task.checkCancellation()
        let key = try read(destination.provider)
        try Task.checkCancellation()
        return try await JournalInsights.generate(entries, prompt: prompt, apiKey: key, destination: destination, focus: focus)
    }

    static func organize(_ plan: LongRecordPlan, destination: InsightPreferences,
                         progress: @Sendable (Int, Int) async -> Void) async throws -> String {
        try Task.checkCancellation()
        let key = try read(destination.provider)
        try Task.checkCancellation()
        return try await JournalInsights.organize(plan, apiKey: key, destination: destination, progress: progress)
    }
}
