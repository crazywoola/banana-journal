import SwiftUI
import ImageIO
import JournalCore

// Link as a standalone test executable with DesignTokens, Appearance,
// JournalMediaView, MemoCard and JournalCore. No user notebook is opened.
@MainActor @Observable final class Notebook {
    var mediaFolder: URL { URL.temporaryDirectory }
    var lastSync: Date?
}

@main
struct MemoCardChecks {
    @MainActor static func main() throws {
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.prohibited)
        #endif
        let note = JournalEntry(day: "2026-12-27", text: "这句话只属于被引用的原文。")
        let raw = "散步之后 **光** 落在小路上。\n- [ ] 买花\n" + JournalReference.markdown(for: note)
        let copy = MemoText.format(raw)
        precondition(copy.contains("光") && copy.contains("☐ 买花"))
        precondition(!copy.contains("**") && !copy.contains("bj-"))
        precondition(!copy.contains(note.id.uuidString) && !copy.contains(note.text))
        precondition(!copy.contains(note.day) && copy.contains("关联日记"))
        let mediaName = UUID().uuidString + ".jpg"
        let paths = "![相片](../Media/\(mediaName)) file:///private/example.png ../Media/\(mediaName)"
        let scrubbed = MemoText.format(paths)
        precondition(!scrubbed.contains(mediaName) && !scrubbed.contains("example.png"))
        precondition(MemoText.date("invalid") == nil)
        let date = MemoText.date(note.day)
        precondition(date?.contains("2026.12.27") == true)
        let sample = "同一座桥，每一天的光都不一样。\n\n我在河边多站了一会儿，等一只白鹭落下来。"

        var cards = Set<Data>()
        for style in MemoStyle.allCases {
            let image = try MemoArtwork.draw(style: style, text: sample, date: date, mood: nil, cover: nil)
            let bytes = try MemoArtwork.png(image)
            precondition(cards.insert(bytes).inserted)
            precondition(image.width == 1200 && image.height > 1050 && image.height <= 5760)
            let source = CGImageSourceCreateWithData(bytes as CFData, nil)!
            precondition(CGImageSourceGetType(source) as String? == "public.png")
            let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
            precondition(metadata[kCGImagePropertyGPSDictionary] == nil)
            // ImageIO synthesizes basic dimensions and color space from the PNG.
            if let exif = metadata[kCGImagePropertyExifDictionary] as? [String: Any] {
                precondition(Set(exif.keys).isSubset(of: ["PixelXDimension", "PixelYDimension", "ColorSpace"]))
            }
            if let folder = ProcessInfo.processInfo.environment["MEMO_PREVIEW_FOLDER"] {
                try bytes.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(style.rawValue).png"))
            }
        }

        let short = try MemoArtwork.draw(style: .hills, text: sample, date: nil, mood: nil, cover: nil)
        let long = try MemoArtwork.draw(style: .hills, text: String(repeating: sample, count: 6),
                                        date: date, mood: "😌", cover: nil)
        precondition(long.height > short.height)
        // A long image should not push all the editing controls offscreen.
        let narrow = MemoPreview.compactBounds(CGSize(width: 320, height: 445))
        precondition(narrow.width <= 280 && narrow.height <= 445 - 250)
        let desktop = CGSize(width: 372, height: 456)
        for bounds in [narrow, desktop] {
            let fit = MemoPreview(bounds: bounds, pixels: long, expanded: false)
            let full = MemoPreview(bounds: bounds, pixels: long, expanded: true)
            precondition(fit.canExpand && fit.height == bounds.height)
            precondition(full.height > fit.height)
            precondition(full.height == bounds.width * CGFloat(long.height) / CGFloat(long.width))
        }
        let compact = MemoPreview(bounds: desktop, pixels: short, expanded: false)
        precondition(!compact.canExpand && compact.height <= desktop.height)
        let coverOnly = try MemoArtwork.draw(style: .ink, text: "", date: nil, mood: nil, cover: short)
        precondition(coverOnly.width == 1200)
        for (value, expected) in [("", MemoError.empty),
                                  (String(repeating: "🌱", count: 9000), .tooLong),
                                  (String(repeating: "🌱\n", count: 120), .tooLong)] {
            do {
                _ = try MemoArtwork.draw(style: .ink, text: value, date: nil, mood: nil, cover: nil)
                preconditionFailure("Oversize or empty copy must never render a partial card")
            } catch let error as MemoError {
                precondition(error == expected)
            }
        }
        print("Verified all three card styles, privacy, PNGs, cover-only entries and long-copy behavior.")
    }
}
