import CoreGraphics
import Foundation

/// Vector data stays in the current session. Only a rendered PNG goes into Media.
public struct SketchDrawing {
    public enum Ink: String, CaseIterable {
        case ink, leaf, honey, quiet
    }

    public struct Stroke {
        public let path: CGPath
        public let width: CGFloat
        public let ink: Ink
        public let marker: Bool

        public init(path: CGPath, width: CGFloat, ink: Ink, marker: Bool) {
            self.path = path
            self.width = width
            self.ink = ink
            self.marker = marker
        }
    }

    // Store only the affected strokes per edit. One eraser drag can remove
    // several strokes, and undo must restore their original compositing order.
    private enum Edit {
        case draw(Stroke)
        case erase([(Int, Stroke)])
    }
    private var undoStack: [Edit] = []
    private var redoStack: [Edit] = []
    public private(set) var strokes: [Stroke] = []
    public private(set) var size: CGSize = .zero
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var isEmpty: Bool { strokes.isEmpty }

    public init() {}

    /// Lock the first sheet's aspect ratio, including when undoing an erasure.
    public func fitted(in available: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return available }
        let scale = min(available.width / size.width, available.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    public mutating func add(_ stroke: Stroke, in sheet: CGSize) {
        guard !stroke.path.isEmpty, stroke.width.isFinite, stroke.width > 0,
              sheet.width.isFinite, sheet.height.isFinite, sheet.width > 0, sheet.height > 0 else { return }
        if size == .zero { size = sheet }
        redoStack.removeAll()
        apply(.draw(stroke))
    }

    /// Sweep between samples so a fast eraser doesn't skip a thin stroke.
    public func hitTest(from start: CGPoint, to end: CGPoint, radius: CGFloat) -> IndexSet {
        guard radius.isFinite, radius > 0 else { return [] }
        let drag = CGMutablePath()
        drag.move(to: start)
        drag.addLine(to: end)
        let area = start == end
            ? CGPath(ellipseIn: CGRect(x: start.x - radius, y: start.y - radius,
                                      width: radius * 2, height: radius * 2), transform: nil)
            : drag.copy(strokingWithWidth: radius * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let bounds = area.boundingBox
        var hits = IndexSet()
        for (index, stroke) in strokes.enumerated() {
            let margin = -stroke.width / 2
            guard stroke.path.boundingBox.insetBy(dx: margin, dy: margin).intersects(bounds) else { continue }
            let outline = stroke.path.copy(strokingWithWidth: stroke.width, lineCap: .round,
                                           lineJoin: .round, miterLimit: 1)
            if outline.intersects(area) { hits.insert(index) }
        }
        return hits
    }

    public mutating func erase(_ indices: IndexSet) {
        let removed = indices.compactMap { strokes.indices.contains($0) ? ($0, strokes[$0]) : nil }
        guard !removed.isEmpty else { return }
        redoStack.removeAll()
        apply(.erase(removed))
    }

    public mutating func undo() {
        guard let edit = undoStack.popLast() else { return }
        switch edit {
        case .draw: strokes.removeLast()
        case .erase(let removed):
            for (index, stroke) in removed { strokes.insert(stroke, at: index) }
        }
        redoStack.append(edit)
    }

    public mutating func redo() {
        guard let edit = redoStack.popLast() else { return }
        apply(edit)
    }

    private mutating func apply(_ edit: Edit) {
        switch edit {
        case .draw(let stroke): strokes.append(stroke)
        case .erase(let removed):
            for (index, _) in removed.reversed() { strokes.remove(at: index) }
        }
        undoStack.append(edit)
    }
}
