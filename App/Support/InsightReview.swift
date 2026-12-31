import Foundation
import JournalCore

enum InsightReviewError: LocalizedError {
    case busy, changed, unavailable

    var errorDescription: String? {
        switch self {
        case .busy: "暂时无法核对最新记录，请稍后重试。"
        case .changed: "原记录已更新或移除，请关闭后重新选择。"
        case .unavailable: "暂时无法写入日记，请稍后重试。"
        }
    }
}

extension Notebook {
    /// Revalidate the exact bytes the author reviewed, including Unicode composition.
    /// Do not silently send an updated version or link a result to a replaced source.
    func checkInsightSources(_ sources: [JournalEntry]) throws {
        guard refreshFiles() else { throw InsightReviewError.busy }
        guard !sources.isEmpty else { throw InsightReviewError.changed }
        for source in sources {
            guard source.deletedAt == nil, let current = entries.first(where: { $0.id == source.id }),
                  current.deletedAt == nil, current.day == source.day,
                  current.text.utf8.elementsEqual(source.text.utf8) else { throw InsightReviewError.changed }
        }
    }

    func saveInsightCopy(_ text: String, sources: [JournalEntry]) throws {
        try checkInsightSources(sources)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let links = sources.map(JournalReference.markdown(for:)).joined(separator: "  ")
        guard !body.isEmpty, quickPost(text: body + "\n\n原文  " + links, mood: nil) else {
            throw InsightReviewError.unavailable
        }
    }
}
