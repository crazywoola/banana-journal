import Foundation

/// All suggestions are computed on demand. The engine never modifies or stores the draft.
public struct JournalSuggestions: Sendable {
    public let tags: [String]
    public let related: [JournalEntry]
    public let tip: String

    public init(text: String, entries: [JournalEntry], excluding: UUID? = nil) {
        let visible = Self.visibleText(text)
        let query = visible.lowercased()
        guard !query.isEmpty else {
            tags = []
            related = []
            tip = "先写下刚发生的一件小事，再补一句当时的感受。"
            return
        }
        let existing = Set(JournalEntry(day: "", text: visible).linkedTopics.map { $0.lowercased() })
        let words = Self.words(query)
        let checklist = query.contains("- [ ]")
        let rules = Self.rules.filter { rule in
            (checklist && rule.tag == "待办") || rule.signals.contains { signal in
                signal.first?.isASCII == true ? words.contains(signal) : query.contains(signal)
            }
        }

        // Only compare entries with evidence in the draft. The user's vocabulary takes
        // priority over generic categories, and each note can vote for a topic once.
        var matches: [Match] = []
        var seen = Set<String>()
        let probes = existing.union(words)
        if !probes.isEmpty {
            for entry in entries where entry.id != excluding && entry.deletedAt == nil {
                if Task.isCancelled { break }
                let body = Self.visibleText(entry.text)
                let normalized = body.lowercased()
                guard normalized != query, !seen.contains(normalized),
                      probes.contains(where: { normalized.contains($0) }) else { continue }
                let topics = JournalEntry(day: entry.day, text: body).linkedTopics
                let names = Set(topics.map { $0.lowercased() })
                let common = existing.intersection(names).count
                let mentions = names.intersection(words)
                let candidates = Self.words(normalized)
                let overlap = words.intersection(candidates)
                var similarity = Double(overlap.count) / sqrt(Double(max(1, words.count * candidates.count)))
                // Keep distinctive names (e.g. SwiftUI) even when one note is longer.
                // A single common two-character word remains a weak connection.
                if overlap.contains(where: { $0.count >= ($0.first?.isASCII == true ? 6 : 3) }) {
                    similarity += 0.4
                }
                guard common > 0 || !mentions.isEmpty || overlap.count >= 2
                        || (overlap.count == 1 && similarity >= 0.25) else { continue }
                let weight = 3 * Double(common) + 2 * Double(mentions.count) + similarity
                seen.insert(normalized)
                matches.append(Match(entry: entry, weight: weight, topics: topics))
            }
        }

        matches.sort {
            $0.weight == $1.weight ? JournalEntry.newestFirst($0.entry, $1.entry) : $0.weight > $1.weight
        }
        related = matches.prefix(3).map(\.entry)

        var votes = [String: Double]()
        var labels = [String: String]()
        for match in matches.prefix(12) {
            var voted = Set<String>()
            for topic in match.topics {
                let key = topic.lowercased()
                guard !existing.contains(key), voted.insert(key).inserted,
                      Self.usableTag(key) else { continue }
                let mentioned = words.contains(key)
                guard mentioned || match.topics.count <= 6 else { continue }
                let contribution = match.weight / sqrt(Double(match.topics.count))
                votes[key, default: 0] += contribution + (mentioned ? 4 : 0)
                if labels[key] == nil { labels[key] = topic }
            }
        }
        for rule in rules where !existing.contains(rule.tag) {
            votes[rule.tag, default: 0] += 1
            labels[rule.tag] = rule.tag
        }
        tags = votes.filter { $0.value >= 0.35 }.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.prefix(3).compactMap { labels[$0.key] }

        if checklist {
            tip = "把每项待办写成一个可完成的动作，再给最重要的一项定个时间。"
        } else if let rule = rules.first {
            tip = rule.tip
        } else if !related.isEmpty {
            tip = "挑一条相关记录对照，补一句这次有哪些新发现。"
        } else if query.contains("？") || query.contains("?") {
            tip = "先写下你目前的猜想，再列出一条可以验证它的线索。"
        } else {
            tip = existing.isEmpty
                ? "想想以后会用什么词找回这条记录，把它写成 #标签 或 [[主题]]。"
                : "用一句话写下这条记录对你意味着什么，方便以后回顾。"
        }
    }

    private struct Match {
        let entry: JournalEntry
        let weight: Double
        let topics: [String]
    }

    private struct Rule {
        let tag: String
        let signals: [String]
        let tip: String
    }

    private static let rules = [
        Rule(tag: "复盘", signals: ["复盘", "回顾", "反思", "教训", "retrospective", "reflection"],
             tip: "对照原来的预期和实际结果，选出下次要改变的一件事。"),
        Rule(tag: "会议", signals: ["会议", "开会", "例会", "会后", "meeting", "standup"],
             tip: "先写会议结论，再补上下一步由谁负责、什么时候完成。"),
        Rule(tag: "待办", signals: ["待办", "明天要", "记得去", "提醒我", "下一步", "计划", "任务", "todo", "task", "deadline", "plan"],
             tip: "把目标拆成一个具体的下一步，写清什么时候做、怎样算完成。"),
        Rule(tag: "心情", signals: ["心情", "感受", "开心", "难过", "焦虑", "沮丧", "紧张", "感动", "快乐", "happy", "anxious", "sad", "mood"],
             tip: "把发生的事和当时的感受分开写，再记一句自己需要什么。"),
        Rule(tag: "阅读", signals: ["读书", "阅读", "读完", "书摘", "读到", "reading", "book"],
             tip: "试着合上书，用自己的话概括一个观点，再举个生活里的例子。"),
        Rule(tag: "学习", signals: ["学到", "学习", "学会", "课程", "知识点", "learn", "learned", "learning", "course"],
             tip: "写下新知识能解决的问题，举一个你以后会用到它的例子。"),
        Rule(tag: "灵感", signals: ["灵感", "想到", "点子", "想法", "idea", "inspiration"],
             tip: "把想法改写成一个能验证的问题，再写下最简单的尝试。"),
        Rule(tag: "运动", signals: ["跑步", "晨跑", "夜跑", "健身", "游泳", "骑行", "瑜伽", "运动", "running", "workout", "cycling", "yoga"],
             tip: "记下这次的时长和身体感受，方便和下一次训练对照。"),
        Rule(tag: "旅行", signals: ["旅行", "旅游", "行程", "出游", "travel", "trip"],
             tip: "记下地点和一个意外的细节，给同一趟旅程加上相同的主题。")
    ]

    // Bound the cost of scanning very large Logseq imports; never suggest from code examples.
    private static func visibleText(_ text: String) -> String {
        String(text.prefix(4096)).outsideCode.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let commonWords: Set<String> = [
        "今天", "明天", "昨天", "最近", "现在", "之前", "以后", "刚才", "晚上", "早上", "下午", "上午", "早晨",
        "自己", "我们", "他们", "这个", "那个", "这些", "一些", "没有", "不是", "什么", "事情", "觉得", "有点",
        "可以", "这样", "如何", "怎么", "所以", "因为", "然后", "还是", "已经", "但是", "需要", "希望", "应该",
        "一个", "一次", "开始", "完成", "继续", "终于", "记录", "问题", "不错", "真的", "非常", "感觉", "发现",
        "the", "and", "for", "from", "with", "that", "this", "was", "were", "are", "have", "will", "had", "has",
        "just", "now", "when", "what", "then", "yesterday", "today", "tomorrow", "some", "about", "not", "how",
        "you", "our", "they", "day", "more", "very", "did", "but", "into", "want", "need", "new", "can"
    ]

    private static func words(_ text: String) -> Set<String> {
        var terms = Set<String>()
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, stop in
            guard let word, word.count >= 2, word.contains(where: \.isLetter),
                  !commonWords.contains(word) else { return }
            if word.count == 2, word.allSatisfy(\.isASCII), !["ai", "ui", "ux", "go"].contains(word) { return }
            terms.insert(word)
            if terms.count >= 48 { stop = true }
        }
        return terms
    }

    private static func usableTag(_ name: String) -> Bool {
        name.count <= 24 && !commonWords.contains(name) && name.contains(where: \.isLetter) &&
        name.wholeMatch(of: #/[\p{L}\p{N}_][\p{L}\p{N}\p{M}_\-/]*/#) != nil
    }
}
