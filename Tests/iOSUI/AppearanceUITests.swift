import XCTest
import UIKit

#if targetEnvironment(simulator) && DEBUG
final class AppearanceUITests: XCTestCase {
    // The picker and main window can update even if the settings sheet stays
    // in its previous appearance. Sample a whole settings row, away from previews.
    @MainActor
    private func isDark(_ row: XCUIElement) throws -> Bool {
        let image = try XCTUnwrap(row.screenshot().image.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return try XCTUnwrap(context.data).load(as: UInt8.self) < 128
    }

    @MainActor
    func testAppearanceAndInput() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["JOURNAL_TEST_RUN"] = UUID().uuidString
        app.launch()

        let settings = app.buttons["设置与导入"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let choices = ["system", "light", "dark"].map { app.buttons["appearance." + $0] }
        XCTAssertTrue(choices[0].waitForExistence(timeout: 5))
        let initial = try XCTUnwrap(choices.first { $0.isSelected })
        addTeardownBlock { @MainActor in
            if initial.isHittable && !initial.isSelected { initial.tap() }
        }
        let row = app.buttons["iCloud 备份"]
        let initialStyle = try isDark(row)
        for choice in choices.reversed() {
            XCTAssertTrue(choice.isHittable)
            XCTAssertEqual(choice.frame.width, choices[0].frame.width, accuracy: 1)
            choice.tap()
            XCTAssertTrue(choice.isSelected)
            XCTAssertEqual(choices.filter(\.isSelected).count, 1)
            let preview = XCTAttachment(screenshot: app.screenshot())
            preview.name = choice.identifier
            preview.lifetime = .keepAlways
            add(preview)
            if choice.identifier != "appearance.system" {
                XCTAssertEqual(try isDark(row), choice.identifier == "appearance.dark")
            }
        }
        initial.tap()
        XCTAssertEqual(try isDark(row), initialStyle)
        app.buttons["关联洞察"].tap()
        let credential = app.secureTextFields.firstMatch
        XCTAssertTrue(credential.waitForExistence(timeout: 5))
        credential.tap()
        let form = XCTAttachment(screenshot: app.screenshot())
        form.name = "Focused empty credential field"
        form.lifetime = .keepAlways
        add(form)
        XCTAssertFalse(app.buttons["获取模型"].isEnabled)
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(app.buttons["数据库与搜索"].waitForExistence(timeout: 5))
    }
}
#endif
