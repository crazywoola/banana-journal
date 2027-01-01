import XCTest
import JournalCore

final class SketchDrawingTests: XCTestCase {
    private let page = CGSize(width: 300, height: 400)

    private func line(_ y: CGFloat, ink: SketchDrawing.Ink = .leaf) -> SketchDrawing.Stroke {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 30, y: y))
        path.addLine(to: CGPoint(x: 160, y: y))
        return .init(path: path, width: 4, ink: ink, marker: ink == .honey)
    }

    func testFastEraserRestoresSeveralStrokesInOneUndoAndPreservesOrder() {
        var drawing = SketchDrawing()
        drawing.add(line(20), in: page)
        drawing.add(line(70, ink: .honey), in: page)
        drawing.add(line(50, ink: .ink), in: page)
        let erased = drawing.hitTest(from: CGPoint(x: 40, y: 10), to: CGPoint(x: 40, y: 58), radius: 4)
        XCTAssertEqual(erased, IndexSet([0, 2]))
        drawing.erase(erased)
        XCTAssertEqual(drawing.strokes.map(\.ink), [.honey])
        drawing.undo()
        XCTAssertEqual(drawing.strokes.map(\.ink), [.leaf, .honey, .ink])
        XCTAssertTrue(drawing.strokes[1].marker)
        drawing.redo()
        XCTAssertEqual(drawing.strokes.map(\.ink), [.honey])
    }

    func testTapEraserHitsOnlyInkAndEmptyEditsKeepRedo() {
        var drawing = SketchDrawing()
        drawing.add(line(20), in: page)
        for (y, expected) in [(20, 1), (23, 1), (27, 0)] {
            let point = CGPoint(x: 55, y: y)
            XCTAssertEqual(drawing.hitTest(from: point, to: point, radius: 3).count, expected)
        }
        drawing.undo()
        drawing.undo()
        XCTAssertTrue(drawing.isEmpty)
        drawing.erase(IndexSet(integer: 0))
        XCTAssertTrue(drawing.canRedo)
        drawing.redo()
        XCTAssertEqual(drawing.strokes.count, 1)
        drawing.erase(IndexSet(integer: 0))
        drawing.undo()
        drawing.add(line(35, ink: .quiet), in: page)
        XCTAssertFalse(drawing.canRedo)
        drawing.redo()
        XCTAssertEqual(drawing.strokes.map(\.ink), [.leaf, .quiet])
    }

    func testSheetKeepsOriginalProportionsAcrossRotationAndUndo() {
        var drawing = SketchDrawing()
        let wide = CGSize(width: 800, height: 160)
        XCTAssertEqual(drawing.fitted(in: wide), wide)
        drawing.add(line(40), in: .zero)
        XCTAssertTrue(drawing.isEmpty)
        drawing.add(line(40), in: page)
        XCTAssertEqual(drawing.fitted(in: wide), CGSize(width: 120, height: 160))
        drawing.undo()
        XCTAssertEqual(drawing.fitted(in: CGSize(width: 150, height: 700)),
                       CGSize(width: 150, height: 200))
        drawing.redo()
        XCTAssertEqual(drawing.size, page)
    }
}
