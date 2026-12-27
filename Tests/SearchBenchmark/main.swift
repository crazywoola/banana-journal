import Foundation

// Compile with JournalCore as shown in CONTRIBUTING.md. This never opens an
// existing notebook and does not need network access or any sync credentials.
func measure<T>(_ operation: () throws -> T) rethrows -> (T, Double) {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try operation()
    return (value, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
}

func run() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("Journal.sqlite")
    let themes = ["东京", "阅读", "通勤", "咖啡", "音乐", "旅行", "跑步", "花园", "散步", "画画"]
    let sentences = [
        "今天把想法留在纸上，等明天再回来读一遍。", "窗外的光线很好，路过的人都慢了下来。",
        "这篇文章有一处很有意思的观察，值得找原文读。", "想把这件事分成几个小步骤，周五再一起回顾。",
        "傍晚开始下雨，关上窗后继续整理桌上的东西。", "和朋友交换了几本书，讨论了各自最喜欢的章节。"
    ]
    var entries = (0..<5000).map { i -> JournalEntry in
        var text = "[[\(themes[i % themes.count])]] #随记\n"
        for j in 0..<16 {
            text += sentences[(i + j * 5) % sentences.count] + "（\(i)-\(j)）"
        }
        text += "\nNote-\(i)-end"
        return JournalEntry(day: String(format: "2025-%02d-%02d", (i / 28) % 12 + 1, i % 28 + 1), text: text)
    }
    let (db, initial) = try measure {
        let db = try JournalDatabase(url: file)
        try db.update(entries)
        return db
    }
    entries[0].text += " 新增段落"
    entries[0].modifiedAt.addTimeInterval(1)
    let (_, update) = try measure { try db.update(entries) }
    let queries = themes + ["东", "东京 纸上", "阅读 关上窗", "画画 朋友", "note-4999-end", "新增段落", "没有匹配的词", "朋友", "#随记"]
    var times = [Double]()
    for term in queries {
        let (hits, elapsed) = try measure { try db.search(term) }
        times.append(elapsed)
        let words = term.split(whereSeparator: \.isWhitespace).map(String.init)
        let expected = Set(entries.filter { entry in
            words.allSatisfy { entry.text.localizedStandardContains($0) }
        }.map(\.id))
        precondition(expected == hits, "Incorrect result for " + term)
        print(String(format: "%7.2f ms  %4d  ", elapsed, hits.count) + term)
    }
    let archive = try JournalDatabase.encode(entries)
    let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    let mib = 1_048_576.0
    print(String(format: "5000 entries, first index %.1f ms, one edit %.1f ms", initial, update))
    print(String(format: "19 queries, median %.2f ms, max %.2f ms", times.sorted()[times.count / 2], times.max()!))
    print(String(format: "Local %.2f MiB, portable %.2f MiB", Double(bytes) / mib, Double(archive.count) / mib))
}

try run()
