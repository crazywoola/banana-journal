import CryptoKit
import Foundation

public struct LogseqPlan: Sendable {
    /// Contains only new or changed entries. Absence never implies deletion.
    public let entries: [JournalEntry]
    public let added: Int
    public let updated: Int
    public let skipped: Int
    public let conflicts: Int
    public let issues: [String]
}

public enum LogseqImporter {
    private enum ImportError: LocalizedError {
        case missingFolder
        case unreadableFolder
        var errorDescription: String? {
            switch self {
            case .missingFolder: "请选择 Logseq 的 journals 文件夹，或包含它的笔记库文件夹。"
            case .unreadableFolder: "无法读取 journals 文件夹，请检查访问权限。"
            }
        }
    }

    private struct Candidate {
        let file: URL
        let name: String
        let isOrg: Bool
        let placeholder: Bool

        init?(_ file: URL) {
            // An evicted document may be represented as .<filename>.icloud.
            let rawName = file.lastPathComponent
            placeholder = rawName.hasPrefix(".") && rawName.hasSuffix(".icloud")
            guard placeholder || !rawName.hasPrefix(".") else { return nil }
            name = placeholder ? String(rawName.dropFirst().dropLast(7)) : rawName
            let ext = (name as NSString).pathExtension.lowercased()
            guard ext == "md" || ext == "org" else { return nil }
            self.file = file
            isOrg = ext == "org"
        }
    }

    /// Call off the main thread while the caller holds access to the selected folder.
    /// Progress counts Markdown and Org candidates, including files reported as issues.
    public static func read(folder: URL, progress: JournalProgress? = nil) throws -> LogseqBatch {
        guard folder.isFileURL, isDirectory(folder) else { throw ImportError.missingFolder }
        let journals = folder.lastPathComponent.lowercased() == "journals"
            ? folder : folder.appendingPathComponent("journals", isDirectory: true)
        guard isDirectory(journals) else { throw ImportError.missingFolder }
        guard let files = try? FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: [])
        else { throw ImportError.unreadableFolder }

        var documents = [LogseqDocument]()
        var issues = [String]()
        let graph = journals.deletingLastPathComponent().lastPathComponent
        let limit = 8 * 1_024 * 1_024
        let candidates = files.compactMap(Candidate.init).sorted { $0.name < $1.name }
        let reporter = JournalProgressReporter(total: candidates.count, progress: progress)
        for (offset, candidate) in candidates.enumerated() {
            try Task.checkCancellation()
            defer { reporter.completed(offset + 1) }
            let file = candidate.file
            let name = candidate.name
            guard let date = LogseqParser.date((name as NSString).deletingPathExtension) else {
                issues.append("\(name) 的文件名不是支持的日期格式。")
                continue
            }
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      (attributes[.referenceCount] as? Int ?? 1) == 1 else {
                    issues.append("\(name) 不是普通文件或存在链接。")
                    continue
                }
                let values = try file.resourceValues(forKeys: [
                    .isAliasFileKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey
                ])
                guard !candidate.placeholder, values.ubiquitousItemDownloadingStatus != .notDownloaded else {
                    issues.append("请先下载 \(name) 再导入。")
                    continue
                }
                guard values.isAliasFile != true, values.ubiquitousItemHasUnresolvedConflicts != true else {
                    issues.append("\(name) 是替身或有未解决的云端冲突。")
                    continue
                }
                let expectedSize = attributes[.size] as? Int
                guard (expectedSize ?? 0) <= limit else {
                    issues.append("\(name) 超过 8 MB。")
                    continue
                }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                // Small daily files need not reserve the entire per-file limit.
                let data = try handle.read(upToCount: (expectedSize ?? limit) + 1) ?? Data()
                if let expectedSize, data.count != expectedSize {
                    issues.append("\(name) 在读取时发生变化，请重新导入。")
                    continue
                }
                guard data.count <= limit, let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
                    issues.append("\(name) 不是有效的 UTF-8 文本或超过 8 MB。")
                    continue
                }
                let key = "logseq:" + digest((graph + "/" + name).precomposedStringWithCanonicalMapping)
                var explicitIDs = Set<String>()
                let blocks = LogseqParser.blocks(text, isOrg: candidate.isOrg).map { text in
                    var sourceID: String?
                    if let id = LogseqParser.blockID(text, isOrg: candidate.isOrg), explicitIDs.insert(id).inserted {
                        sourceID = key + "|id:" + id
                    }
                    return LogseqBlock(text: text, hash: digest(text), explicitID: sourceID)
                }
                documents.append(LogseqDocument(key: key, day: date.day, noon: date.noon,
                                                 isOrg: candidate.isOrg, blocks: blocks))
            } catch {
                issues.append("无法读取 \(name)，请检查权限及文件是否已下载。")
            }
        }
        documents.sort { $0.day < $1.day }
        reporter.finish()
        return LogseqBatch(documents: documents, issues: issues)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true && values?.isAliasFile != true
    }
}

private func digest(_ value: String) -> String {
    Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
}

fileprivate struct LogseqBlock: Sendable {
    let text: String
    let hash: String
    let explicitID: String?
}

fileprivate struct LogseqDocument: Sendable {
    let key: String
    let day: String
    let noon: Date
    let isOrg: Bool
    let blocks: [LogseqBlock]

    /// Count all source occurrences, including edits a user can opt out of applying.
    var preferredIDs: [String] {
        var occurrences = [String: Int]()
        return blocks.map { block in
            if let id = block.explicitID { return id }
            let n = occurrences[block.hash, default: 0] + 1
            occurrences[block.hash] = n
            return key + "|" + block.hash + ":" + String(n)
        }
    }

    /// Reserve each prior row at most once, even for repeated identical blocks.
    func matches(in entries: [JournalEntry], preferredIDs: [String]) -> [JournalEntry?] {
        guard !entries.isEmpty else { return Array(repeating: nil, count: blocks.count) }
        let old = entries.sorted(by: JournalEntry.newestFirst)
        var byID = [String: Int]()
        var byHash = [String: [Int]]()
        var byOriginal = [String: [Int]]()
        var byLocal = [String: [Int]]()
        for index in old.indices.reversed() {
            guard let id = old[index].sourceID else { continue }
            // Before 1.4, code samples could claim the UUID of a genuine
            // block, and a first-line ID was saved under a content hash.
            // Recognize both without changing any previously imported UUID.
            let text = old[index].text
            let explicit = id.contains("|id:")
            if explicit && !LogseqParser.startsWithCode(text, isOrg: isOrg) {
                byID[id] = index
            } else if let hash = old[index].sourceHash {
                let current = digest(text)
                if current == hash {
                    if !explicit { byID[id] = index }
                    if let uuid = LogseqParser.blockID(text, isOrg: isOrg) {
                        let alias = key + "|id:" + uuid
                        if byID[alias] == nil { byID[alias] = index }
                    }
                    byHash[hash, default: []].append(index)
                } else {
                    // An editor may have deliberately changed a real block
                    // into code. Its original source ID must still match.
                    if explicit { byID[id] = index }
                    byOriginal[hash, default: []].append(index)
                    byLocal[current, default: []].append(index)
                }
            }
        }
        var taken = Set<Int>()
        var positions = blocks.indices.map { i -> Int? in
            guard let index = byID[preferredIDs[i]],
                  blocks[i].explicitID != nil || old[index].sourceHash == blocks[i].hash,
                  taken.insert(index).inserted else { return nil }
            return index
        }
        func assign(_ candidates: inout [String: [Int]], includeExplicit: Bool = false) {
            for i in blocks.indices where positions[i] == nil && (includeExplicit || blocks[i].explicitID == nil) {
                while let index = candidates[blocks[i].hash]?.popLast() {
                    if taken.insert(index).inserted {
                        positions[i] = index
                        break
                    }
                }
            }
        }
        assign(&byHash)
        // A locally edited legacy row can still match an unchanged source
        // byte-for-byte, even if it now has a recognized property on line one.
        assign(&byOriginal, includeExplicit: true)
        // A local edit and a source edit may have converged. Only consider current
        // text after consuming every unchanged source occurrence.
        assign(&byLocal)
        matchReplacements(in: old, positions: &positions)
        return positions.map { index in index.map { old[$0] } }
    }

    /// Compare the gaps between known neighbours. Appending a new row outside a gap
    /// shouldn't turn a previously declined edit inside that gap into a new entry.
    private func matchReplacements(in old: [JournalEntry], positions: inout [Int?]) {
        let anchors = positions.indices.filter { positions[$0] != nil } + [blocks.count]
        let indices = positions.compactMap { $0 } + [old.count]
        // Reordered anchors make positional inference unsafe.
        guard zip(indices, indices.dropFirst()).allSatisfy({ $0 < $1 }) else { return }
        var newStart = 0, oldStart = 0
        for (newEnd, oldEnd) in zip(anchors, indices) {
            let incoming = newStart..<newEnd
            let prior = oldStart..<oldEnd
            // For a same-length file, retain a same-line candidate only when the
            // entire old gap is still on the same side of both known neighbours.
            let aligned = blocks.count == old.count && newStart <= oldStart && oldEnd <= newEnd
            for i in incoming where blocks[i].explicitID == nil {
                let index: Int
                if incoming.count == prior.count {
                    index = oldStart + (i - newStart)
                } else if aligned && prior.contains(i) {
                    index = i
                } else {
                    continue
                }
                if old[index].sourceID?.contains("|id:") != true { positions[i] = index }
            }
            newStart = newEnd + 1
            oldStart = oldEnd + 1
        }
    }

    /// The journal has a day, but no creation times. In descending feeds, place insertions
    /// between their matched neighbours without rewriting timestamps of existing entries.
    func dates(for matches: [JournalEntry?]) -> [Date] {
        var dates = [Date]()
        var i = 0
        while i < matches.count {
            if let entry = matches[i] {
                dates.append(entry.createdAt)
                i += 1
                continue
            }
            let start = i
            while i < matches.count && matches[i] == nil { i += 1 }
            let count = i - start
            let next = i < matches.count ? matches[i]?.createdAt : nil
            let previous = dates.last ?? next?.addingTimeInterval(Double(count + 1)) ?? noon.addingTimeInterval(1)
            let step = next.map { previous.timeIntervalSince($0) / Double(count + 1) } ?? 1
            for offset in 1...count {
                dates.append(previous.addingTimeInterval(-Double(offset) * step))
            }
        }
        return dates
    }
}

public struct LogseqBatch: Sendable {
    fileprivate let documents: [LogseqDocument]
    fileprivate let issues: [String]

    public func plan(existing: [JournalEntry], now: Date = Date()) -> LogseqPlan {
        let imported = existing.filter { $0.sourceID?.hasPrefix("logseq:") == true }
        let byFile = Dictionary(grouping: imported) { String(($0.sourceID ?? "").prefix { $0 != "|" }) }
        var changes = [JournalEntry]()
        var added = 0, skipped = 0, conflicts = 0
        for document in documents {
            let old = byFile[document.key] ?? []
            var sourceIDs = Set(old.compactMap(\.sourceID))
            let preferred = document.preferredIDs
            var overflow = document.blocks.count
            let matches = document.matches(in: old, preferredIDs: preferred)
            let dates = document.dates(for: matches)
            for (i, block) in document.blocks.enumerated() {
                if var entry = matches[i] {
                    if entry.sourceHash == block.hash {
                        skipped += 1
                        continue
                    }
                    guard entry.deletedAt == nil,
                          entry.text == block.text || digest(entry.text) == entry.sourceHash else {
                        conflicts += 1
                        continue
                    }
                    entry.text = block.text
                    entry.sourceHash = block.hash
                    entry.modifiedAt = now
                    changes.append(entry)
                } else {
                    var sourceID = preferred[i]
                    // A prior edit can still own a slot from its original text.
                    while !sourceIDs.insert(sourceID).inserted {
                        overflow += 1
                        sourceID = document.key + "|" + block.hash + ":" + String(overflow)
                    }
                    // Independent first imports on two devices must identify the same entry.
                    changes.append(JournalEntry(id: UUID.stable(sourceID), day: document.day,
                                                createdAt: dates[i], modifiedAt: now, text: block.text,
                                                sourceID: sourceID, sourceHash: block.hash))
                    added += 1
                }
            }
        }
        return LogseqPlan(entries: changes, added: added, updated: changes.count - added,
                          skipped: skipped, conflicts: conflicts, issues: issues)
    }
}
