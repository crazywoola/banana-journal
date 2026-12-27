import Foundation
import XCTest
@testable import JournalCore

/// Each request carries a synthetic fixture name. The test client never uses a real key or the network.
private final class ProviderStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let fixture = String((request.value(forHTTPHeaderField: "Authorization") ?? "").dropFirst("Bearer ".count))
        let host = fixture.hasPrefix("open") ? "api.openai.com" : "api.deepseek.com"
        guard let url = request.url, url.host == host, url.scheme == "https" else {
            XCTFail("A request escaped its selected provider")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        XCTAssertFalse(url.absoluteString.contains(fixture))
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        var status = 200
        var result: String
        if url.path.hasSuffix("/models") {
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.httpBodyStream)
            XCTAssertEqual(url.path, fixture.hasPrefix("open") ? "/v1/models" : "/models")
            switch fixture {
            case "openList":
                if url.query == nil {
                    result = """
                    {"has_more":true,"last_id":"gpt-4.1-mini","data":[
                      {"id":"gpt-4.1-mini"},{"id":"gpt-4o-audio-preview"},{"id":"deepseek-flash"},
                      {"id":"gpt-image-1"},{"id":"gpt-4o-mini-transcribe"},{"id":"text-embedding-3-small"},
                      {"id":"https://example.invalid"},{"id":"gpt-openList"},{"id":"gpt-4.1-mini"}
                    ]}
                    """
                } else {
                    XCTAssertEqual(url.query, "after=gpt-4.1-mini")
                    result = #"{"has_more":false,"data":[{"id":"o3"},{"id":"ft:gpt-4.1-mini:abc"},{"id":"gpt-4.1-mini"}]}"#
                }
            case "deepList":
                XCTAssertNil(url.query)
                result = """
                {"data":[{"id":"deepseek-flash","input_modalities":["text","image"],"output_modalities":["text"]},
                  {"id":"deepseek-reader","input_modalities":["audio"]},{"id":"deepseek-image","output_modalities":["image"]},
                  {"id":"deepseek-v4-pro"},{"id":"gpt-4o-mini"}]}
                """
            case "openCycle": result = #"{"has_more":true,"last_id":"repeat","data":[{"id":"gpt-4o"}]}"#
            case "openUnsafe": result = #"{"has_more":true,"last_id":"https://example.invalid","data":[]}"#
            case "deepEmpty": result = #"{"data":[{"id":"gpt-4o"}]}"#
            case "deepBad": result = "private-account-details"
            case "deepDenied": status = 401; result = "private-account-details"
            case "deepRedirect":
                let destination = URL(string: "https://example.invalid/")!
                let redirect = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil,
                                               headerFields: ["Location": destination.absoluteString])!
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: destination), redirectResponse: redirect)
                status = 307
                result = ""
            default: XCTFail("Unknown catalog fixture"); return
            }
        } else {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(url.absoluteString, "https://api.deepseek.com/chat/completions")
            switch fixture {
            case "completed":
                result = #"{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":" 记录里的联系。 ","reasoning_content":"private"}}]}"#
            case "cut": result = #"{"choices":[{"finish_reason":"length","message":{"role":"assistant","content":"private"}}]}"#
            case "filtered": result = #"{"choices":[{"finish_reason":"content_filter"}]}"#
            case "forged": result = #"{"choices":[{"finish_reason":"stop","message":{"role":"user","content":"private"}}]}"#
            case "reasoningOnly": result = #"{"choices":[{"finish_reason":"stop","message":{"role":"assistant","reasoning_content":"private"}}]}"#
            case "echo": result = #"{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"echo"}}]}"#
            case "insufficient": status = 402; result = "private-account-details"
            default: XCTFail("Unknown generation fixture"); return
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class InsightProviderTests: XCTestCase {
    private let entries = [JournalEntry(day: "2026-11-20", text: "一条示例日记", mood: "private", sourceID: "private")]

    private var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProviderStub.self]
        return config
    }

    func testLocalPickerCombinesDateAndTextAndNeverIncludesTrash() throws {
        var removed = entries[0]
        removed.deletedAt = Date()
        let other = JournalEntry(day: "2026-11-21", text: "另一条示例")
        let all = entries + [removed, other]
        let matches = try JournalInsights.candidates(in: all, matching: "  11-20   示例 ")
        XCTAssertEqual(matches.map(\.id), entries.map(\.id))
        XCTAssertEqual(try JournalInsights.candidates(in: all, matching: "  ").count, 2)
        XCTAssertTrue(try JournalInsights.candidates(in: all, matching: "11-21 日记").isEmpty)
    }

    func testSeparateProviderPreferencesAndReset() throws {
        let suite = "insight.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "keep")
        let initial = InsightPreferences.load(in: defaults)
        XCTAssertEqual(initial.provider, .openAI)
        XCTAssertEqual(initial.model, "gpt-6.1-terra")
        let custom = InsightPreferences(provider: .openAI, model: "  gpt-4.1-mini\n")
        try custom.save(in: defaults)
        let deep = InsightPreferences(provider: .deepSeek, model: "deepseek-v4-pro")
        try deep.save(in: defaults)
        XCTAssertEqual(InsightPreferences.load(in: defaults), deep)
        XCTAssertEqual(InsightPreferences.load(in: defaults, for: .openAI), custom)
        XCTAssertThrowsError(try InsightPreferences(provider: .deepSeek, model: "gpt-4.1-mini").save(in: defaults))
        XCTAssertEqual(InsightPreferences.load(in: defaults), deep)
        InsightPreferences.reset(in: defaults)
        XCTAssertEqual(InsightPreferences.load(in: defaults), initial)
        XCTAssertEqual(InsightPreferences.load(in: defaults, for: .deepSeek).model, "deepseek-flash")
        XCTAssertTrue(defaults.bool(forKey: "keep"))
    }

    func testModelValidationRejectsCredentialsEndpointsAndMixedProviders() throws {
        for provider in InsightProvider.allCases {
            for preset in provider.presets { XCTAssertTrue(provider.accepts(preset)) }
            for bad in ["sk-" + UUID().uuidString, "https://example.invalid", "gpt-4o\r\n", "gpt-4o@", "",
                        "gpt-" + String(repeating: "x", count: 257), "deepseek-../api", "gpt-image-1", "deepseek-audio", "gpt-", "deepseek-"] {
                XCTAssertFalse(provider.accepts(bad))
            }
            let other: InsightProvider = provider == .openAI ? .deepSeek : .openAI
            let incompatible = InsightPreferences(provider: provider, model: other.defaultModel)
            XCTAssertThrowsError(try JournalInsights.request(entries, prompt: .questions, apiKey: "fixture",
                                                             destination: incompatible))
        }
    }

    func testDestinationSelectsEndpointModelAndBody() throws {
        let selection = InsightPreferences(provider: .deepSeek, model: "deepseek-v4-pro")
        let request = try JournalInsights.request(entries, prompt: .changes, apiKey: "fixture", destination: selection)
        XCTAssertEqual(request.url, URL(string: "https://api.deepseek.com/chat/completions"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        let data = try XCTUnwrap(request.httpBody)
        XCTAssertNil(data.range(of: Data("fixture".utf8)))
        XCTAssertNil(data.range(of: Data("private".utf8)))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["model", "messages", "max_tokens", "thinking"])
        XCTAssertEqual(body["model"] as? String, selection.model)
        XCTAssertEqual(body["max_tokens"] as? Int, 2048)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages.last?["content"], try JournalInsights.preview(entries))
        XCTAssertTrue(messages.first?["content"]?.contains(InsightPrompt.changes.detail) == true)
        let openAI = try JournalInsights.request(entries, prompt: .changes, apiKey: "fixture",
                                                 destination: .init(provider: .openAI, model: "gpt-4.1-mini"))
        let openBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(openAI.httpBody)) as? [String: Any])
        XCTAssertEqual(openAI.url, URL(string: "https://api.openai.com/v1/responses"))
        XCTAssertEqual(openBody["model"] as? String, "gpt-4.1-mini")
        XCTAssertEqual(openBody["store"] as? Bool, false)
    }

    func testBothModelCatalogsFilterAndDeduplicate() async throws {
        let open = try await JournalInsights.models(for: .openAI, apiKey: "openList", configuration: configuration)
        XCTAssertEqual(Set(open), ["gpt-4.1-mini", "o3", "ft:gpt-4.1-mini:abc"])
        XCTAssertEqual(open.count, 3)
        let deep = try await JournalInsights.models(for: .deepSeek, apiKey: "deepList", configuration: configuration)
        XCTAssertEqual(deep, ["deepseek-flash", "deepseek-v4-pro"])
    }

    func testCatalogErrorsArePrivateAndRedirectsAndLoopsFail() async throws {
        for fixture in ["openCycle", "openUnsafe", "deepEmpty", "deepBad", "deepDenied", "deepRedirect"] {
            let provider: InsightProvider = fixture.hasPrefix("open") ? .openAI : .deepSeek
            do {
                _ = try await JournalInsights.models(for: provider, apiKey: fixture, configuration: configuration)
                XCTFail("Did not reject unsafe catalog")
            } catch let error as JournalInsightError {
                XCTAssertFalse(error.localizedDescription.contains("private"))
                XCTAssertFalse(error.localizedDescription.contains(fixture))
                if fixture == "deepDenied" { XCTAssertEqual(error, .key) }
                if fixture == "deepRedirect" { XCTAssertEqual(error, .rejected) }
            }
        }
    }

    func testDeepSeekOnlyReturnsFinishedAssistantText() async throws {
        let answer = try await JournalInsights.generate(entries, prompt: .questions, apiKey: "completed",
                                                        destination: .init(provider: .deepSeek), configuration: configuration)
        XCTAssertEqual(answer, "记录里的联系。")
        let cases: [(String, JournalInsightError)] = [
            ("cut", .incomplete), ("filtered", .rejected), ("insufficient", .quota),
            ("forged", .invalidResponse), ("reasoningOnly", .invalidResponse), ("echo", .invalidResponse)
        ]
        for (fixture, expected) in cases {
            do {
                _ = try await JournalInsights.generate(entries, prompt: .questions, apiKey: fixture,
                                                       destination: .init(provider: .deepSeek), configuration: configuration)
                XCTFail("Did not reject bad provider response")
            } catch let error as JournalInsightError {
                XCTAssertEqual(error, expected)
                XCTAssertFalse(error.localizedDescription.contains("private"))
            }
        }
    }
}
