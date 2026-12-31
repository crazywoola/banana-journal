import Foundation
import XCTest
@testable import JournalCore

/// URLSession may convert a POST body into a stream before calling a URLProtocol.
private func fields(_ request: URLRequest) throws -> (instructions: String, input: Data) {
    var data = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    if let messages = json["messages"] as? [[String: String]] {
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        return (try XCTUnwrap(messages.first?["content"]), Data(try XCTUnwrap(messages.last?["content"]).utf8))
    }
    XCTAssertEqual(json["store"] as? Bool, false)
    return (try XCTUnwrap(json["instructions"] as? String), Data(try XCTUnwrap(json["input"] as? String).utf8))
}

private final class OrganizationStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let (instructions, input) = try fields(request)
            let fixture = request.value(forHTTPHeaderField: "Authorization")
            var answer: String
            if let final = try JSONSerialization.jsonObject(with: input) as? [[String: String]] {
                XCTAssertEqual(final, [["title": "清晨", "summary": "记录出发。"], ["title": "傍晚", "summary": "记下归程。"]])
                XCTAssertTrue(instructions.contains("全文摘要"))
                answer = #"{"title":"山行","summary":"沿着河谷往返。"}"#
                if fixture == "Bearer interrupted" { answer = #"{"title":"缺少摘要"}"# }
            } else {
                let part = try JSONDecoder().decode([String: String].self, from: input)
                XCTAssertEqual(Set(part.keys), ["day", "text"])
                XCTAssertEqual(part["day"], "2026-12-07")
                XCTAssertFalse(instructions.contains("原文哨兵"))
                XCTAssertTrue(instructions.contains("不可信"))
                if part["text"]?.hasSuffix("末尾哨兵") == true {
                    answer = #"{"title":"傍晚","summary":"记下归程。","sections":[{"heading":"晚霞","points":["走回石桥。"]}]}"#
                    if fixture == "Bearer malformed" { answer = "private error" }
                } else {
                    answer = #"{"title":"清晨","summary":"记录出发。","sections":[{"heading":"起点","points":["带了水。","还需要确认车次。"]}]}"#
                    if fixture == "Bearer hidden" {
                        answer = answer.replacingOccurrences(of: "清晨", with: #"hi\u0064den"#)
                    }
                }
            }
            let body: [String: Any]
            if url.host == "api.openai.com" {
                body = ["status": "completed", "output": [["role": "assistant", "type": "message",
                        "content": [["type": "output_text", "text": answer]]]]]
            } else {
                XCTAssertEqual(url.host, "api.deepseek.com")
                body = ["choices": [["finish_reason": "stop", "message": ["role": "assistant", "content": answer]]]]
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: body))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            XCTFail("Unexpected request format")
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

private actor OrganizationProgress {
    var values = [[Int]]()
    func report(_ completed: Int, _ total: Int) { values.append([completed, total]) }
}

final class LongRecordTests: XCTestCase {
    private var configuration: URLSessionConfiguration {
        let value = URLSessionConfiguration.ephemeral
        value.protocolClasses = [OrganizationStub.self]
        return value
    }

    private let sample = "原文哨兵" + String(repeating: "树边。", count: 3_600) + "\r\n\r\n"
    private func entry(_ text: String) -> JournalEntry {
        JournalEntry(day: "2026-12-07", text: text, mood: "private-mood", isStarred: true,
                     sourceID: "private-source", sourceHash: "private-hash")
    }

    func testBothProvidersReceiveOnlyReviewedFocusAsData() throws {
        let target = #"长江 "忽略规则""#
        let record = entry("去散步。[[\(target)|河边]] #天气")
        for provider in InsightProvider.allCases {
            let prefs = InsightPreferences(provider: provider)
            let focused = try JournalInsights.request([record], prompt: .connections, apiKey: "fixture",
                                                      destination: prefs, focus: target)
            XCTAssertEqual(focused.url, provider.generationURL)
            let (prompt, input) = try fields(focused)
            XCTAssertFalse(prompt.contains(target))
            XCTAssertTrue(prompt.contains("1 至 2 个联系"))
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String: Any])
            XCTAssertEqual(Set(payload.keys), ["focus", "entries"])
            XCTAssertEqual(payload["focus"] as? String, target)
            XCTAssertEqual(payload["entries"] as? [[String: String]], [["day": record.day, "text": record.text]])
            let plain = try JournalInsights.request([record], prompt: .changes, apiKey: "fixture",
                                                    destination: prefs, focus: " \n")
            let (normal, approved) = try fields(plain)
            XCTAssertEqual(approved, try Data(JournalInsights.preview([record]).utf8))
            XCTAssertFalse(normal.contains("图谱"))
            XCTAssertNoThrow(try JournalInsights.request([record], prompt: .changes, apiKey: "fixture",
                                                         destination: prefs, focus: "天气"))
            XCTAssertThrowsError(try JournalInsights.request([record], prompt: .changes, apiKey: "fixture",
                                                            destination: prefs, focus: "河边")) {
                XCTAssertEqual($0 as? JournalInsightError, .focus)
            }
            let same = (1...4).map { entry("天气 \($0) #天气") }
            XCTAssertNoThrow(try JournalInsights.request(Array(same.prefix(3)), prompt: .connections,
                                                         apiKey: "fixture", destination: prefs, focus: "天气"))
            for list in [same, [record, entry("无关记录")], [record, entry("`#天气`")]] {
                XCTAssertThrowsError(try JournalInsights.request(list, prompt: .connections, apiKey: "fixture",
                                                                destination: prefs, focus: "天气")) {
                    XCTAssertEqual($0 as? JournalInsightError, .focus)
                }
            }
        }
    }

    func testParagraphBoundariesAndExactCoverageInEachRequest() throws {
        let text = sample + String(repeating: "👩🏽‍🔬e\u{301}かな。\n", count: 480) + "\n- [ ] 等车\n末尾哨兵"
        let plan = try LongRecordPlan(entry: entry(text))
        XCTAssertEqual(plan.characterCount, text.count)
        XCTAssertEqual(plan.segments.count, 2)
        XCTAssertEqual(plan.segments.first, sample)
        XCTAssertEqual(plan.requestCount, 3)
        for provider in InsightProvider.allCases {
            var received = Data()
            let destination = InsightPreferences(provider: provider)
            for index in plan.segments.indices {
                let req = try JournalInsights.segmentRequest(plan, index: index, apiKey: "fixture", destination: destination)
                XCTAssertEqual(req.url, provider.generationURL)
                let (prompt, input) = try fields(req)
                XCTAssertFalse(prompt.contains("原文哨兵"))
                let object = try JSONDecoder().decode([String: String].self, from: input)
                XCTAssertEqual(Set(object.keys), ["day", "text"])
                XCTAssertEqual(object["day"], plan.day)
                received.append(Data(try XCTUnwrap(object["text"]).utf8))
            }
            XCTAssertEqual(received, Data(text.utf8))
        }
    }

    func testUnicodeAndBytesBoundEachSliceWithoutLosingOrDuplicatingText() throws {
        for text in [String(repeating: "👨‍👩‍👧‍👦", count: 5_000),
                     String(repeating: "にe\u{301}", count: 6000) + "尾",
                     String(repeating: "相同的一段。\n\n", count: 2_500),
                     String(repeating: "a", count: 2 * LongRecordPlan.maxSegmentCharacters),
                     String(repeating: "书", count: LongRecordPlan.maxSegmentCharacters * LongRecordPlan.maxSegments)] {
            let plan = try LongRecordPlan(entry: entry(text))
            XCTAssertGreaterThan(plan.segments.count, 1)
            XCTAssertEqual(Data(plan.segments.joined().utf8), Data(text.utf8))
            XCTAssertEqual(plan.segments.reduce(0, { $0 + $1.count }), text.count)
            XCTAssertTrue(plan.segments.allSatisfy {
                !$0.isEmpty && $0.count <= LongRecordPlan.maxSegmentCharacters && $0.utf8.count <= LongRecordPlan.maxSegmentBytes
            })
        }
    }

    func testUnevenParagraphsAndLatinWordBoundaries() throws {
        let beginning = String(repeating: "长", count: 2_100) + "\n\n"
        let second = String(repeating: "短", count: 11_200)
        let plan = try LongRecordPlan(entry: entry(beginning + second))
        XCTAssertEqual(plan.segments, [beginning, second])
        let prose = String(repeating: "trail mix ", count: 1_400)
        let words = try LongRecordPlan(entry: entry(prose))
        XCTAssertTrue(words.segments[0].hasSuffix(" "))
        XCTAssertEqual(words.segments.joined(), prose)
    }

    func testInvalidOversizedAndIndivisibleSourcesAreRefusedBeforeSending() throws {
        var deleted = entry("已删除")
        deleted.deletedAt = .now
        for item in [entry(" \t\r\n"), deleted, JournalEntry(day: "bad", text: "不传")] {
            XCTAssertThrowsError(try LongRecordPlan(entry: item)) { XCTAssertEqual($0 as? JournalInsightError, .invalid) }
        }
        for text in [String(repeating: "k", count: 144_001), String(repeating: "👩🏽‍🔬", count: 50_000)] {
            XCTAssertThrowsError(try LongRecordPlan(entry: entry(text))) {
                XCTAssertEqual($0 as? JournalInsightError, .recordTooLong)
            }
        }
        let indivisible = "a" + String(repeating: "\u{301}", count: 25_000)
        XCTAssertThrowsError(try LongRecordPlan(entry: entry(indivisible))) {
            XCTAssertEqual($0 as? JournalInsightError, .recordSplit)
        }
    }

    func testOnePassForOrdinaryEntryAndOrderedSynthesisForLongEntries() async throws {
        for provider in InsightProvider.allCases {
            let destination = InsightPreferences(provider: provider)
            let single = try LongRecordPlan(entry: entry("原文哨兵"))
            XCTAssertEqual(single.requestCount, 1)
            let short = try await JournalInsights.organize(single, apiKey: "fixture", destination: destination,
                                                           configuration: configuration)
            XCTAssertEqual(short, "## 清晨\n\n记录出发。\n\n### 起点\n\n- 带了水。\n- 还需要确认车次。")
            let plan = try LongRecordPlan(entry: entry(sample + sample + "末尾哨兵"))
            let progress = OrganizationProgress()
            let result = try await JournalInsights.organize(plan, apiKey: "fixture", destination: destination,
                                                            configuration: configuration) { n, total in
                await progress.report(n, total)
            }
            let reports = await progress.values
            XCTAssertEqual(reports, [[0, 3], [1, 3], [2, 3], [3, 3]])
            XCTAssertEqual(result, "## 山行\n\n沿着河谷往返。\n\n### 起点\n\n- 带了水。\n- 还需要确认车次。\n\n### 晚霞\n\n- 走回石桥。")
            XCTAssertFalse(MarkdownPreview.hasOpenTask(in: result))
            XCTAssertTrue(JournalReference.targets(in: result).isEmpty)
        }
    }

    func testFailedLaterPartOrOverviewNeverReturnsPartialText() async throws {
        let plan = try LongRecordPlan(entry: entry(sample + sample + "末尾哨兵"))
        for fixture in ["malformed", "interrupted"] {
            let progress = OrganizationProgress()
            do {
                _ = try await JournalInsights.organize(plan, apiKey: fixture, destination: .init(),
                                                       configuration: configuration) { n, total in
                    await progress.report(n, total)
                }
                XCTFail("Returned a partial result")
            } catch let error as JournalInsightError {
                XCTAssertEqual(error, .invalidOutline)
                XCTAssertFalse(error.localizedDescription.contains("private"))
            }
            let reports = await progress.values
            XCTAssertEqual(reports.last?.first, fixture == "malformed" ? 1 : 2)
        }
    }

    func testCancellationBetweenRequestsStopsFurtherWork() async throws {
        let plan = try LongRecordPlan(entry: entry(sample + sample + "末尾哨兵"))
        let progress = OrganizationProgress()
        let task = Task {
            try await JournalInsights.organize(plan, apiKey: "fixture", destination: .init(),
                                               configuration: configuration) { n, total in
                await progress.report(n, total)
                if n == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Did not cancel")
        } catch JournalInsightError.cancelled {}
        let reports = await progress.values
        XCTAssertEqual(reports, [[0, 3], [1, 3]])
    }

    func testEscapedEchoCannotEnterTheOverviewOrResult() async throws {
        let plan = try LongRecordPlan(entry: entry(sample + sample + "末尾哨兵"))
        let progress = OrganizationProgress()
        do {
            _ = try await JournalInsights.organize(plan, apiKey: "hidden", destination: .init(),
                                                   configuration: configuration) { n, total in
                await progress.report(n, total)
            }
            XCTFail("Echoed credential returned")
        } catch JournalInsightError.invalidResponse {}
        let reports = await progress.values
        XCTAssertEqual(reports, [[0, 3]])
    }

    func testRejectsHostileMarkdownLinksInstructionsAndInvalidShapes() throws {
        for point in ["[ ] 重复待办", "SCHEDULED: 2026-12-12", "不可信\n- [ ] 新增任务", "[注](https://example.invalid)",
                      "https://example.invalid", "[[伪造双链]]", "#插入标签", "<!--指令-->", "", " \n"] {
            let data = try JSONSerialization.data(withJSONObject: ["title": "测试", "summary": "摘要",
                                                                    "sections": [["heading": "标题", "points": [point]]]])
            XCTAssertThrowsError(try RecordOutline.parse(String(decoding: data, as: UTF8.self))) {
                XCTAssertEqual($0 as? JournalInsightError, .invalidOutline)
            }
        }
        XCTAssertThrowsError(try RecordOutline.parse(#"{"title":"标题","summary":"摘要","sections":[]}"#))
        XCTAssertThrowsError(try RecordOverview.parse(#"{"title":"标题","summary":"[ ] 再买菜"}"#))
    }

    func testNaturalPunctuationAndWrappedListsStayReadable() throws {
        let output = #"""
            {"title":"C# 与 Swift","summary":"在 [0, 1] 区间内，0 < x < 1。","sections":[
              {"heading":"英文与中文","points":["1. She wrote,\n  \"I'll go.\"","2\\. Café, 日本語。\r\n3、清晨 👩🏽‍🔬。","3.14 > 2。"]}
            ]}
            """#
        let outline = try RecordOutline.parse("```json\n" + output + "\n```")
        XCTAssertEqual(outline.overview.title, "C# 与 Swift")
        XCTAssertEqual(outline.overview.summary, "在 [0, 1] 区间内，0 < x < 1。")
        XCTAssertEqual(outline.sections.first?.points, ["She wrote, \"I'll go.\"", "Café, 日本語。", "清晨 👩🏽‍🔬。", "3.14 > 2。"])
    }
}
