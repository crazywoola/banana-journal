import Foundation

/// A provider determines both endpoints and the local keychain namespace.
/// The OpenAI raw value preserves the service name used in earlier versions.
public enum InsightProvider: String, CaseIterable, Sendable {
    case openAI = "OpenAI"
    case deepSeek = "DeepSeek"

    public var presets: [String] {
        switch self {
        case .openAI: ["gpt-6.1-terra", "gpt-6-luna", "gpt-6.2-sol", "gpt-6.3-astra"]
        case .deepSeek: ["deepseek-flash", "deepseek-v4-pro"]
        }
    }

    public var defaultModel: String { presets[0] }

    var generationURL: URL {
        switch self {
        case .openAI: URL(string: "https://api.openai.com/v1/responses")!
        case .deepSeek: URL(string: "https://api.deepseek.com/chat/completions")!
        }
    }

    var modelsURL: URL {
        switch self {
        case .openAI: URL(string: "https://api.openai.com/v1/models")!
        case .deepSeek: URL(string: "https://api.deepseek.com/models")!
        }
    }

    /// The model ID is plain text in preferences. Reject keys, URLs, controls and
    /// incompatible families there as well as when parsing a remote catalog.
    public func accepts(_ id: String) -> Bool {
        guard Self.isIdentifier(id), !id.lowercased().contains("sk-") else { return false }
        let name = id.lowercased()
        let base = name.hasPrefix("ft:") ? String(name.dropFirst(3).prefix { $0 != ":" }) : name
        guard !["image", "audio", "transcribe", "tts", "realtime", "embedding", "moderation",
                "search-preview", "instruct", "whisper", "deep-research"].contains(where: base.contains)
        else { return false }
        switch self {
        case .deepSeek:
            return name.hasPrefix("deepseek-") && name.count > "deepseek-".count
        case .openAI:
            let isReasoner = base.range(of: #"^o[0-9]+(-|$)"#, options: .regularExpression) != nil
            return isReasoner || ["gpt-", "chatgpt-"].contains { base.hasPrefix($0) && base.count > $0.count }
        }
    }

    static func isIdentifier(_ id: String) -> Bool {
        (1...256).contains(id.utf8.count) && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || [45, 46, 58, 95].contains($0)
        }
    }
}

/// A fixed destination for one reviewed request. Only the selected provider
/// and its last model are stored here. Credentials are managed by the app.
public struct InsightPreferences: Equatable, Sendable {
    public let provider: InsightProvider
    public let model: String
    private static let providerKey = "insights.provider"
    private static func modelKey(_ provider: InsightProvider) -> String {
        "insights.model." + provider.rawValue
    }

    public init(provider: InsightProvider = .openAI, model: String? = nil) {
        self.provider = provider
        self.model = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? provider.defaultModel
    }

    public static func load(in defaults: UserDefaults, for requested: InsightProvider? = nil) -> Self {
        let provider = requested ?? defaults.string(forKey: providerKey).flatMap(InsightProvider.init) ?? .openAI
        let stored = defaults.string(forKey: modelKey(provider)).flatMap { provider.accepts($0) ? $0 : nil }
        return Self(provider: provider, model: stored)
    }

    public func save(in defaults: UserDefaults) throws {
        guard provider.accepts(model) else { throw JournalInsightError.model }
        defaults.set(model, forKey: Self.modelKey(provider))
        defaults.set(provider.rawValue, forKey: Self.providerKey)
    }

    public static func reset(in defaults: UserDefaults) {
        defaults.removeObject(forKey: providerKey)
        for provider in InsightProvider.allCases {
            defaults.removeObject(forKey: modelKey(provider))
        }
    }
}
